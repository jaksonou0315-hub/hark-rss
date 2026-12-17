import SwiftUI

// MARK: - 1.23.276 电台播放页（NOW PLAYING 大卡的封面 / 台名点进来）
// 手机 / 窄屏：一栏居中（最宽 520）；iPad 横屏 / 宽窗口：左边大封面 + 台名，右边频谱、控制、收藏 / 睡眠 / AirPlay / 分享、音量、快速切台。
// 下拉或点左上角收起。
// 1.23.278 背景换成全屏风景壁纸（A 蓝海 / B 紫极光 / C 粉日落 / D 绿森林，按台的颜色选，没有台 = 紫极光），
// 柔和暗渐变 + 很慢的漂移和流光（用户特许的动画，只有这一页会动），换台交叉淡入；播放时播放键后面有声波涟漪；
// 「减弱动态效果」时壁纸静止、没有涟漪。控件改透明玻璃；进度 / 音量条不动；布局和功能不变。

struct RadioPlayerView: View {
    @ObservedObject private var radio = RadioStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @Environment(\.dismiss) private var dismiss
    @State private var drag: CGFloat = 0
    @State private var showSleep = false

    /// 正在放的台；没放就显示首页电台 / 第一个
    private var station: RadioStation? { RadioAccent.station }

    var body: some View {
        GeometryReader { geo in
            let size: CGSize = geo.size
            ZStack {
                if let s = station {
                    RadioLiveWallpaper(wallpaper: RadioWallpaper.of(s))
                    content(s, size: size)
                } else {
                    RadioLiveWallpaper(wallpaper: RadioWallpaper.fallback)
                    Text("还没有电台").foregroundStyle(.secondary)
                }
            }
        }
        .offset(y: drag)
        .overlay(alignment: .topLeading) { closeButton }
        .sheet(isPresented: $showSleep) { RadioSleepSheet() }
        .radioToastHost()
        .environment(\.colorScheme, .dark)
        .onAppear { RadioListenClock.shared.start() }
    }

    private var dismissDrag: some Gesture {
        DragGesture(minimumDistance: 20, coordinateSpace: .global)
            .onChanged { v in
                if v.translation.height > 0 && abs(v.translation.height) > abs(v.translation.width) {
                    drag = v.translation.height
                }
            }
            .onEnded { v in
                if v.translation.height > 140 || v.predictedEndTranslation.height > 320 {
                    dismiss()
                } else {
                    withAnimation(.spring(response: 0.35, dampingFraction: 0.85)) { drag = 0 }
                }
            }
    }

    private var closeButton: some View {
        Button { dismiss() } label: {
            Image(systemName: "chevron.down")
                .font(.system(size: 17, weight: .bold))
                .foregroundStyle(.white)
                .frame(width: 44, height: 44)
                .radioGlassCircle()
        }
        .buttonStyle(.plain)
        .padding(.leading, 16)
        .padding(.top, 6)
        .accessibilityLabel("收起")
    }

    @ViewBuilder private func content(_ s: RadioStation, size: CGSize) -> some View {
        let split: Bool = size.width >= 820 && size.width > size.height * 0.95
        if split {
            splitLayout(s, size: size)
        } else {
            stackLayout(s, size: size)
        }
    }

    // MARK: 一栏

    private func stackLayout(_ s: RadioStation, size: CGSize) -> some View {
        // 1.23.284 按参考图 B：左上小封面 + 台名，中部大玻璃控制卡，卡下音量，底部玻璃波浪
        let colW: CGFloat = min(size.width - 32, 560)
        let cardW: CGFloat = min(size.width * 0.86, 560)
        let cardH: CGFloat = min(max(size.height * 0.25, 190), 250)
        let waveH: CGFloat = size.height * 0.22
        let live: Bool = radio.station(for: player.current)?.id == s.id
        let playing: Bool = live && player.playing
        return ZStack(alignment: .bottom) {
            RadioGlassWave(on: playing)
                .frame(height: waveH)
                .frame(maxWidth: .infinity)
                .ignoresSafeArea(edges: .bottom)
            VStack(spacing: 0) {
                RadioPlayerHeader(station: s, width: colW)
                    .frame(width: colW)
                    .padding(.top, 58)
                    .contentShape(Rectangle())
                    .gesture(dismissDrag)
                Spacer(minLength: 16)
                RadioControlCard(station: s, width: cardW, height: cardH, showSleep: $showSleep)
                volume
                    .frame(width: cardW)
                    .padding(.top, 14)
                Spacer(minLength: 0)
                    .frame(height: waveH * 0.72)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        }
    }

    /// 音量条（样式不改，和原来一样）
    private var volume: some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.fill").foregroundStyle(.white.opacity(0.8))
            SystemVolumeSlider(tint: .white)
                .frame(height: 34)
            Image(systemName: "speaker.wave.3.fill").foregroundStyle(.white.opacity(0.8))
        }
        .padding(.horizontal, 22)
        .frame(minHeight: 62)
        .musicGlassCapsule()
    }

    // MARK: 左右两栏（iPad 宽）

    private func splitLayout(_ s: RadioStation, size: CGSize) -> some View {
        let total: CGFloat = min(size.width - 64, 1080)
        let left: CGFloat = total * 0.46
        let right: CGFloat = total - left - 48
        let cover: CGFloat = min(left - 20, size.height * 0.56, 460)
        return HStack(alignment: .center, spacing: 48) {
            VStack(spacing: 22) {
                topLabel
                RadioPlayerCover(station: s, size: cover)
                RadioPlayerTitle(station: s)
            }
            .frame(width: left)
            .contentShape(Rectangle())
            .gesture(dismissDrag)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 22) {
                    RadioPlayerControls(station: s, showSleep: $showSleep)
                    RadioQuickSwitch(current: s.id)
                }
                .padding(.vertical, 40)
            }
            .frame(width: right)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    private var topLabel: some View {
        VStack(spacing: 10) {
            Capsule().fill(Color.white.opacity(0.35)).frame(width: 40, height: 5)
            Text("正在直播").font(.headline).kerning(3).foregroundStyle(.white.opacity(0.6))
        }
        .padding(.top, 8)
    }
}

/// 1.23.278 播放页大封面：有台标用台标；没有就用这个台的壁纸 + 首字母；外面一圈玻璃高光和壁纸色的柔光
struct RadioPlayerCover: View {
    let station: RadioStation
    let size: CGFloat

    var body: some View {
        let wall: RadioWallpaper = RadioWallpaper.of(station)
        let inner: CGFloat = max(size - 12, 40)
        return face(wall, inner)
            .padding(6)
            .radioGlass(inner * 0.16 + 6, tint: RadioPalette.glacier.opacity(0.08))
            .shadow(color: wall.glow.opacity(0.45), radius: 34, y: 10)
    }

    @ViewBuilder private func face(_ wall: RadioWallpaper, _ inner: CGFloat) -> some View {
        if station.logo != nil {
            RadioLogo(station: station, size: inner, letter: true)
        } else {
            RadioWallpaperCover(wallpaper: wall, name: station.name, size: inner)
        }
    }
}

/// 台名、分类 · 格式、LIVE + 已收听、当前歌名（ICY / HLS 里读到的）
struct RadioPlayerTitle: View {
    let station: RadioStation
    @ObservedObject private var player = MusicPlayer.shared

    var body: some View {
        VStack(spacing: 8) {
            Text(station.name)
                .font(.system(size: 30, weight: .heavy))
                .foregroundStyle(.white)
                .shadow(color: Color.black.opacity(0.3), radius: 8, y: 2)
                .multilineTextAlignment(.center)
                .lineLimit(2)
                .minimumScaleFactor(0.7)
            Text(subtitle).font(.title3).foregroundStyle(RadioPalette.glacier.opacity(0.72)).lineLimit(1)
            if let now = nowTitle {
                Text(now).font(.subheadline).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
            }
            HStack(spacing: 14) {
                RadioLivePill()
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text("已收听 " + RadioListenClock.text(RadioListenClock.shared.elapsed(ctx.date)))
                        .font(.body).monospacedDigit()
                        .foregroundStyle(.white.opacity(0.7))
                }
            }
            .padding(.top, 4)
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

/// 频谱 + 上一台 / 播放 / 下一台 + 四个功能 + 音量
struct RadioPlayerControls: View {
    let station: RadioStation
    @Binding var showSleep: Bool
    @ObservedObject private var radio = RadioStore.shared
    @ObservedObject private var player = MusicPlayer.shared

    private var live: Bool { radio.station(for: player.current)?.id == station.id }
    private var on: Bool { live && player.playing }

    var body: some View {
        VStack(spacing: 22) {
            RadioSpectrum(color: RadioWallpaper.of(station).glow, on: on)
                .frame(height: 56)
            transport
            actions
            volume
        }
    }

    private var transport: some View {
        HStack(spacing: 0) {
            step("backward.fill", -1, label: "上一台")
            Spacer()
            playButton
            Spacer()
            step("forward.fill", 1, label: "下一台")
        }
        .padding(.horizontal, 36)
    }

    private func step(_ icon: String, _ d: Int, label: String) -> some View {
        Button { RadioToast.shared.showIf(RadioPlay.step(d, from: station)) } label: {
            Image(systemName: icon).font(.system(size: 22, weight: .semibold)).foregroundStyle(.white)
                .frame(width: 60, height: 60)
                .radioGlassCircle()
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(label)
    }

    private var playButton: some View {
        Button {
            if live { player.toggle() } else { RadioToast.shared.showIf(RadioPlay.play(station)) }
        } label: {
            ZStack {
                if live && player.loading {
                    ProgressView().tint(.white).controlSize(.large)
                } else {
                    Image(systemName: on ? "pause.fill" : "play.fill")
                        .font(.system(size: 36, weight: .bold))
                        .foregroundStyle(.white)
                        .offset(x: on ? 0 : 3)
                }
            }
            .frame(width: 84, height: 84)
            .radioGlassCircle(tint: RadioPalette.glacier.opacity(0.10))
            .shadow(color: RadioWallpaper.of(station).glow.opacity(0.45), radius: 18)
            .background { ripple }
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? "暂停" : "播放")
    }

    /// 播放时播放键后面一圈圈扩散的声波涟漪（不挡点按）
    private var ripple: some View {
        RadioRipple(color: RadioPalette.glacier, on: on)
            .frame(width: 190, height: 190)
            .allowsHitTesting(false)
    }

    private var actions: some View {
        HStack(spacing: 0) {
            favButton
            sleepButton
            airplay
            share
        }
    }

    private var favButton: some View {
        let fav: Bool = radio.isFav(station.id)
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { radio.toggleFav(station.id) }
            RadioToast.shared.show(fav ? "已取消收藏" : "已收藏 \(station.name)")
        } label: {
            RadioActionLabel(icon: fav ? "heart.fill" : "heart", title: "收藏",
                             tint: fav ? Color(red: 1, green: 0.36, blue: 0.42) : .white)
                .symbolEffect(.bounce, value: fav)
        }
        .buttonStyle(.plain)
        .accessibilityLabel(fav ? "取消收藏" : "收藏")
    }

    private var sleepButton: some View {
        Button { showSleep = true } label: {
            if let end = player.sleepAt {
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    RadioActionLabel(icon: "moon.fill", title: RadioListenClock.text(max(end.timeIntervalSince(ctx.date), 0)),
                                     tint: Color(red: 1, green: 0.8, blue: 0.45))
                }
            } else {
                RadioActionLabel(icon: "moon", title: "睡眠定时", tint: .white)
            }
        }
        .buttonStyle(.plain)
        .accessibilityLabel("睡眠定时")
    }

    private var airplay: some View {
        ZStack {
            RadioActionLabel(icon: "airplayaudio", title: "AirPlay", tint: .white)
            RoutePickerButton(tint: .clear)
                .frame(width: 64, height: 66)
                .opacity(0.02)
        }
        .accessibilityLabel("AirPlay")
    }

    @ViewBuilder private var share: some View {
        if let u = URL(string: station.url) {
            ShareLink(item: u, subject: Text(station.name), message: Text(station.name)) {
                RadioActionLabel(icon: "square.and.arrow.up", title: "分享", tint: .white)
            }
            .buttonStyle(.plain)
        } else {
            RadioActionLabel(icon: "square.and.arrow.up", title: "分享", tint: .white).opacity(0.4)
        }
    }

    private var volume: some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.fill").foregroundStyle(.white.opacity(0.8))
            SystemVolumeSlider(tint: .white)
                .frame(height: 34)
            Image(systemName: "speaker.wave.3.fill").foregroundStyle(.white.opacity(0.8))
        }
        .padding(.horizontal, 22)
        .frame(minHeight: 62)
        .musicGlassCapsule()
    }
}

struct RadioActionLabel: View {
    let icon: String
    let title: String
    let tint: Color
    var body: some View {
        VStack(spacing: 6) {
            Image(systemName: icon).font(.system(size: 20, weight: .medium)).foregroundStyle(tint)
                .frame(width: 54, height: 40)
                .radioGlass(12, tint: tint == .white ? nil : tint.opacity(0.16))
            Text(title).font(.subheadline).monospacedDigit().foregroundStyle(.white.opacity(0.75)).lineLimit(1)
        }
        .frame(maxWidth: .infinity, minHeight: 56)
        .contentShape(Rectangle())
    }
}

/// 频谱条（装饰：直播流拿不到真实频谱；播放时按时间起伏，暂停时停住）
struct RadioSpectrum: View {
    let color: Color
    let on: Bool
    private let bars: Int = 32

    var body: some View {
        TimelineView(.animation(minimumInterval: 1.0 / 30.0, paused: !on)) { ctx in
            Canvas { g, size in
                draw(g, size: size, t: ctx.date.timeIntervalSinceReferenceDate)
            }
        }
        .accessibilityHidden(true)
    }

    private func draw(_ g: GraphicsContext, size: CGSize, t: Double) {
        let n: CGFloat = CGFloat(bars)
        let gap: CGFloat = 5
        let w: CGFloat = max((size.width - gap * (n - 1)) / n, 2)
        let shading = GraphicsContext.Shading.linearGradient(
            Gradient(colors: [color.opacity(0.8), RadioPalette.lavender.opacity(0.85), RadioPalette.glacier.opacity(0.9)]),
            startPoint: CGPoint(x: 0, y: size.height), endPoint: CGPoint(x: 0, y: 0))
        for i in 0..<bars {
            let h: CGFloat = size.height * level(i, t)
            let x: CGFloat = CGFloat(i) * (w + gap)
            let rect = CGRect(x: x, y: size.height - h, width: w, height: h)
            g.fill(Path(roundedRect: rect, cornerRadius: w / 2), with: shading)
        }
    }

    private func level(_ i: Int, _ t: Double) -> CGFloat {
        let d: Double = Double(i)
        let edge: Double = 0.55 + 0.45 * abs(cos(d / Double(bars) * .pi))
        if !on { return CGFloat(0.18 + 0.12 * edge) }
        let a: Double = sin(t * 4.1 + d * 0.55)
        let b: Double = sin(t * 6.7 + d * 1.31)
        let v: Double = (a * 0.6 + b * 0.4 + 1) / 2
        return CGFloat(0.22 + 0.78 * v * edge)
    }
}

/// 快速切台：一排小台标，当前台白框；换台时滚到中间
struct RadioQuickSwitch: View {
    let current: UUID
    @ObservedObject private var radio = RadioStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("快速切台").font(.headline).foregroundStyle(.white.opacity(0.6))
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 14) {
                        ForEach(radio.stations) { s in item(s) }
                    }
                    .padding(.vertical, 6)
                    .padding(.horizontal, 4)
                }
                .scrollClipDisabled()
                .onAppear { proxy.scrollTo(current, anchor: .center) }
                .onChange(of: current) { _, id in
                    withAnimation(.snappy) { proxy.scrollTo(id, anchor: .center) }
                }
            }
        }
    }

    private func item(_ s: RadioStation) -> some View {
        let on: Bool = s.id == current
        return Button {
            RadioToast.shared.showIf(RadioPlay.tap(s))
        } label: {
            RadioLogo(station: s, size: 60, letter: true)
                .padding(4)
                .overlay {
                    if on {
                        RoundedRectangle(cornerRadius: 17, style: .continuous).stroke(RadioPalette.glacier, lineWidth: 3)
                    }
                }
        }
        .buttonStyle(.plain)
        .id(s.id)
        .accessibilityLabel(s.name)
    }
}
