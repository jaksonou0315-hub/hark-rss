import SwiftUI

// MARK: - 1.23.284 电台播放页（手机一栏）按参考图 B 重排
// 左上：小封面 + 台名 / 分类·格式 / LIVE；中部：大玻璃控制卡（宽约 86%、高约屏幕 1/4，卡内不显示文字）
// 卡里上排 快退（上一台）· 玻璃水泡暂停 · 快进（下一台），下排 收藏 / 睡眠 / AirPlay / 分享 四个细线图标等距；
// 卡下音量条（不改）；底部玻璃波浪：播放时缓慢起伏，暂停 / 减弱动态效果时停住（电台播放页动态特许）。
// iPad 宽屏两栏布局不变。

/// 左上角：小封面 + 台名信息
struct RadioPlayerHeader: View {
    let station: RadioStation
    let width: CGFloat
    @ObservedObject private var player = MusicPlayer.shared

    var body: some View {
        let cover: CGFloat = min(width * 0.39, 170)
        return HStack(alignment: .top, spacing: width * 0.045) {
            RadioPlayerCover(station: station, size: cover)
            VStack(alignment: .leading, spacing: 8) {
                Text(station.name)
                    .font(.system(size: 26, weight: .heavy))
                    .foregroundStyle(.white)
                    .shadow(color: Color.black.opacity(0.3), radius: 8, y: 2)
                    .lineLimit(2)
                    .minimumScaleFactor(0.6)
                Text(subtitle)
                    .font(.body)
                    .foregroundStyle(RadioPalette.glacier.opacity(0.78))
                    .lineLimit(1)
                if let now = nowTitle {
                    Text(now).font(.subheadline).foregroundStyle(.white.opacity(0.72)).lineLimit(1)
                }
                RadioLivePill().padding(.top, 2)
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text("已收听 " + RadioListenClock.text(RadioListenClock.shared.elapsed(ctx.date)))
                        .font(.footnote).monospacedDigit()
                        .foregroundStyle(.white.opacity(0.6))
                }
            }
            .padding(.top, cover * 0.12)
            Spacer(minLength: 0)
        }
    }

    private var subtitle: String {
        let fmt: String = RadioStore.formatLabel(station)
        guard let g = station.group, !g.isEmpty else { return fmt }
        return g + " · " + fmt
    }

    private var nowTitle: String? {
        guard RadioStore.shared.station(for: player.current)?.id == station.id else { return nil }
        guard let t = player.radioNowTitle, !t.isEmpty else { return nil }
        return t
    }
}

/// 大玻璃控制卡：卡里没有文字
struct RadioControlCard: View {
    let station: RadioStation
    let width: CGFloat
    let height: CGFloat
    @Binding var showSleep: Bool
    @ObservedObject private var radio = RadioStore.shared
    @ObservedObject private var player = MusicPlayer.shared

    private var live: Bool { radio.station(for: player.current)?.id == station.id }
    private var on: Bool { live && player.playing }

    var body: some View {
        let radius: CGFloat = min(width * 0.085, 30)
        return VStack(spacing: 0) {
            transport
                .frame(height: height * 0.66)
            actions
                .frame(height: height * 0.30)
            Spacer(minLength: 0)
        }
        .frame(width: width, height: height)
        .radioGlass(radius, tint: RadioPalette.lavender.opacity(0.14))
        .shadow(color: RadioPalette.inkShadow.opacity(0.5), radius: 22, y: 10)
    }

    // MARK: 上排：快退 · 暂停泡 · 快进，分别在 25% / 50% / 75%

    private var transport: some View {
        let bubble: CGFloat = min(width * 0.26, height * 0.52, 120)
        let glyph: CGFloat = min(width * 0.085, 34)
        return HStack(spacing: 0) {
            step("backward.fill", -1, glyph: glyph, label: "上一台")
                .frame(maxWidth: .infinity)
            playButton(bubble)
                .frame(maxWidth: .infinity)
            step("forward.fill", 1, glyph: glyph, label: "下一台")
                .frame(maxWidth: .infinity)
        }
        .padding(.horizontal, width * 0.08)
        .padding(.top, height * 0.06)
    }

    private func step(_ icon: String, _ d: Int, glyph: CGFloat, label: String) -> some View {
        Button { RadioToast.shared.showIf(RadioPlay.step(d, from: station)) } label: {
            Image(systemName: icon)
                .font(.system(size: glyph, weight: .regular))
                .foregroundStyle(Color.white.opacity(0.82))
                .frame(width: glyph * 2, height: glyph * 2)
                .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private func playButton(_ d: CGFloat) -> some View {
        Button {
            if live { player.toggle() } else { RadioToast.shared.showIf(RadioPlay.play(station)) }
        } label: {
            ZStack {
                RadioBubble(diameter: d)
                if live && player.loading {
                    ProgressView().tint(.white).controlSize(.large)
                } else {
                    Image(systemName: on ? "pause.fill" : "play.fill")
                        .font(.system(size: d * 0.34, weight: .bold))
                        .foregroundStyle(Color.white.opacity(0.92))
                        .offset(x: on ? 0 : d * 0.03)
                }
            }
            .frame(width: d, height: d)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? "暂停" : "播放")
    }

    // MARK: 下排：四个细线图标，12.5 / 37.5 / 62.5 / 87.5%

    private var actions: some View {
        HStack(spacing: 0) {
            favButton.frame(maxWidth: .infinity)
            sleepButton.frame(maxWidth: .infinity)
            airplay.frame(maxWidth: .infinity)
            share.frame(maxWidth: .infinity)
        }
    }

    private var iconSize: CGFloat { min(width * 0.062, 24) }

    private func icon(_ name: String, tint: Color = Color.white.opacity(0.8)) -> some View {
        Image(systemName: name)
            .font(.system(size: iconSize, weight: .light))
            .foregroundStyle(tint)
            .frame(width: 48, height: 44)
            .contentShape(Rectangle())
    }

    private var favButton: some View {
        let fav: Bool = radio.isFav(station.id)
        let tint: Color = fav ? Color(red: 1, green: 0.42, blue: 0.5) : Color.white.opacity(0.8)
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { radio.toggleFav(station.id) }
            RadioToast.shared.show(fav ? "已取消收藏" : "已收藏 \(station.name)")
        } label: {
            icon(fav ? "heart.fill" : "heart", tint: tint)
                .symbolEffect(.bounce, value: fav)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(fav ? "取消收藏" : "收藏")
    }

    private var sleepButton: some View {
        let active: Bool = player.sleepAt != nil
        let tint: Color = active ? Color(red: 1, green: 0.8, blue: 0.45) : Color.white.opacity(0.8)
        return Button { showSleep = true } label: {
            icon(active ? "moon.fill" : "moon", tint: tint)
        }
        .buttonStyle(.plain)
        .accessibilityLabel("睡眠定时")
    }

    private var airplay: some View {
        ZStack {
            icon("airplayaudio")
            RoutePickerButton(tint: .clear)
                .frame(width: 48, height: 44)
                .opacity(0.02)
        }
        .accessibilityLabel("AirPlay")
    }

    @ViewBuilder private var share: some View {
        if let u = URL(string: station.url) {
            ShareLink(item: u, subject: Text(station.name), message: Text(station.name)) {
                icon("square.and.arrow.up")
            }
            .buttonStyle(.plain)
            .accessibilityLabel("分享")
        } else {
            icon("square.and.arrow.up").opacity(0.4)
        }
    }
}

/// 玻璃水泡（暂停键底）：通透 + 顶部高光 + 白细边
struct RadioBubble: View {
    let diameter: CGFloat

    var body: some View {
        let hl: LinearGradient = LinearGradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0.0)],
                                                startPoint: .top, endPoint: .center)
        let rim: LinearGradient = LinearGradient(colors: [Color.white.opacity(0.85), Color.white.opacity(0.15), Color.white.opacity(0.45)],
                                                 startPoint: .topLeading, endPoint: .bottomTrailing)
        let fill: RadialGradient = RadialGradient(colors: [RadioPalette.lavender.opacity(0.10), RadioPalette.glacier.opacity(0.26)],
                                                  center: .center, startRadius: 0, endRadius: diameter * 0.55)
        return ZStack {
            Circle().fill(.ultraThinMaterial)
            Circle().fill(fill)
            Ellipse()
                .fill(hl)
                .frame(width: diameter * 0.72, height: diameter * 0.42)
                .offset(y: -diameter * 0.2)
            Circle().strokeBorder(rim, lineWidth: 1.2)
        }
        .frame(width: diameter, height: diameter)
        .shadow(color: RadioPalette.night.opacity(0.35), radius: diameter * 0.12, y: diameter * 0.05)
    }
}

/// 底部玻璃波浪：三层半透明正弦带 + 白色高光线；播放时缓慢起伏，暂停 / 减弱动态效果时停住
struct RadioGlassWave: View {
    let on: Bool
    @Environment(\.accessibilityReduceMotion) private var reduceMotion

    var body: some View {
        let still: Bool = !on || reduceMotion
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: still)) { ctx in
            Canvas { g, size in
                RadioGlassWave.draw(g, size: size, t: ctx.date.timeIntervalSinceReferenceDate)
            }
        }
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    private struct Layer {
        let base: CGFloat
        let amp: CGFloat
        let len: CGFloat
        let speed: Double
        let phase: Double
        let top: Color
        let bottom: Color
    }

    private static let layers: [Layer] = [
        Layer(base: 0.30, amp: 0.10, len: 1.25, speed: 0.35, phase: 0.0,
              top: RadioPalette.lavender.opacity(0.35), bottom: RadioPalette.night.opacity(0.25)),
        Layer(base: 0.42, amp: 0.08, len: 0.95, speed: -0.28, phase: 1.7,
              top: RadioPalette.lavender.opacity(0.45), bottom: RadioPalette.night.opacity(0.35)),
        Layer(base: 0.55, amp: 0.06, len: 0.80, speed: 0.22, phase: 3.1,
              top: RadioPalette.glacier.opacity(0.30), bottom: RadioPalette.night.opacity(0.55))
    ]

    static func draw(_ g: GraphicsContext, size: CGSize, t: Double) {
        for l in layers {
            let path: Path = wavePath(l, size: size, t: t, closed: true)
            let shading = GraphicsContext.Shading.linearGradient(
                Gradient(colors: [l.top, l.bottom]),
                startPoint: CGPoint(x: 0, y: size.height * (l.base - l.amp)),
                endPoint: CGPoint(x: 0, y: size.height))
            g.fill(path, with: shading)
            let line: Path = wavePath(l, size: size, t: t, closed: false)
            g.stroke(line, with: .color(Color.white.opacity(0.45)), lineWidth: 1.2)
        }
    }

    private static func y(_ l: Layer, x: CGFloat, size: CGSize, t: Double) -> CGFloat {
        let k: Double = Double(x / (size.width * l.len)) * 2 * .pi
        let a: Double = sin(k + t * l.speed * 2 * .pi * 0.25 + l.phase)
        let b: Double = sin(k * 1.9 - t * l.speed * 0.8 + l.phase * 0.6) * 0.35
        return size.height * l.base + size.height * l.amp * CGFloat(a + b)
    }

    private static func wavePath(_ l: Layer, size: CGSize, t: Double, closed: Bool) -> Path {
        var p = Path()
        let step: CGFloat = 6
        var x: CGFloat = 0
        p.move(to: CGPoint(x: 0, y: y(l, x: 0, size: size, t: t)))
        while x <= size.width {
            x += step
            p.addLine(to: CGPoint(x: x, y: y(l, x: x, size: size, t: t)))
        }
        if closed {
            p.addLine(to: CGPoint(x: size.width, y: size.height))
            p.addLine(to: CGPoint(x: 0, y: size.height))
            p.closeSubpath()
        }
        return p
    }
}
