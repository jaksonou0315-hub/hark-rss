import SwiftUI

// MARK: - 1.23.394 电台播放页复刻定版图部件（玻璃泡大封面 / 页码点 / 标题 / FM 刻度卡 / 大玻璃圆钮 / 音量 / 收藏分享）
// 比例照图（393 屏宽）：玻璃泡约 68% 屏宽、厚清玻璃环，FM 深色胶囊压泡底；台名 27 粗体 + FM 描边芯片；
// 刻度卡 / 音量 / 收藏分享约 88% 屏宽圆角玻璃；上一台 / 下一台 72、播放 104 清玻璃圆钮。

/// 玻璃泡大封面：厚透明清玻璃环 + 圆形封面 + 高光，底部深色 FM 胶囊（电平 + 频率 MHz，读不出频率显格式）
struct RadioCreamCover: View {
    let station: RadioStation
    let size: CGFloat
    @ObservedObject private var player = MusicPlayer.shared

    private var live: Bool { RadioStore.shared.station(for: player.current)?.id == station.id }

    var body: some View {
        ZStack(alignment: .bottom) {
            ZStack {
                // 厚玻璃泡：真 Glass.clear 在封面之下（不盖图不折射），环面靠高光边 + 内圈细边显厚度
                RadioGlassSurface(shape: Circle(), tint: RadioVintage.creamGlassTint)
                coverFace
                Circle()
                    .stroke(LinearGradient(colors: [Color.white.opacity(0.85), Color.white.opacity(0.15),
                                                    RadioVintage.amberLight.opacity(0.45)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: size * 0.012)
                    .padding(size * 0.012)
                Circle()
                    .stroke(Color.white.opacity(0.35), lineWidth: 1)
                    .padding(size * 0.075)
                Ellipse()
                    .fill(LinearGradient(colors: [Color.white.opacity(0.55), Color.white.opacity(0)],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: size * 0.58, height: size * 0.27)
                    .offset(x: -size * 0.07, y: -size * 0.31)
                    .allowsHitTesting(false)
            }
            .frame(width: size, height: size)
            .shadow(color: RadioVintage.brown.opacity(0.30), radius: size * 0.09, y: size * 0.04)
            fmCapsule
                .offset(y: 16)
        }
        .padding(.bottom, 16)
    }

    @ViewBuilder private var coverFace: some View {
        let face: CGFloat = size * 0.86
        if station.logo != nil {
            MusicCover(cover: station.logo, size: face, corner: face / 2)
                .clipShape(Circle())
        } else {
            ZStack {
                RadioSceneFill(name: station.name, width: face, height: face)
                Text(RadioArt.initial(station.name))
                    .font(.system(size: face * 0.36, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.94))
                    .shadow(color: Color.black.opacity(0.30), radius: face * 0.03, y: face * 0.01)
            }
            .frame(width: face, height: face)
            .clipShape(Circle())
        }
    }

    private var fmCapsule: some View {
        HStack(spacing: 8) {
            RadioLevel(color: .white, on: live && player.playing, bars: 4, height: 11)
            Text(fmText)
                .font(.subheadline.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(Color.white)
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .frame(height: 36)
        .background {
            Capsule().fill(RadioVintage.brown.opacity(0.55))
            RadioGlassSurface(shape: Capsule(), tint: RadioVintage.brown.opacity(0.18), interactive: true)
        }
    }

    private var fmText: String {
        if let v = RadioFreq.value(station.name) { return "FM " + RadioFreq.text(v) + " MHz" }
        return RadioStore.formatLabel(station)
    }
}

/// 玻璃泡下页码点（照图：一长两圆，静态指示）
struct RadioPlayerDots: View {
    var body: some View {
        HStack(spacing: 6) {
            Capsule().fill(RadioVintage.ink).frame(width: 16, height: 5)
            Circle().fill(RadioVintage.ink.opacity(0.35)).frame(width: 5, height: 5)
            Circle().fill(RadioVintage.ink.opacity(0.35)).frame(width: 5, height: 5)
        }
        .accessibilityHidden(true)
    }
}

/// 台名 + FM 描边芯片 / 正在播放·分类 / 当前歌名或已收听（真实数据，不写假主持人）
struct RadioCreamTitle: View {
    let station: RadioStation
    @ObservedObject private var player = MusicPlayer.shared

    private var live: Bool { RadioStore.shared.station(for: player.current)?.id == station.id }

    var body: some View {
        VStack(spacing: 7) {
            HStack(spacing: 9) {
                Text(station.name)
                    .font(.system(size: 27, weight: .heavy))
                    .foregroundStyle(RadioVintage.ink)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.65)
                if let f = RadioFreq.label(station) {
                    HStack(spacing: 4) {
                        Circle().fill(RadioVintage.ink).frame(width: 5, height: 5)
                        Text(f)
                            .font(.caption.weight(.bold))
                            .monospacedDigit()
                            .foregroundStyle(RadioVintage.ink)
                    }
                    .padding(.horizontal, 9)
                    .padding(.vertical, 4)
                    .background { Capsule().stroke(RadioVintage.ink.opacity(0.35), lineWidth: 1) }
                    .fixedSize()
                }
            }
            Text(subtitle)
                .font(.system(size: 15, weight: .medium))
                .foregroundStyle(RadioVintage.ink)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            thirdLine
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var thirdLine: some View {
        if let now = nowTitle {
            Text(now)
                .font(.footnote)
                .foregroundStyle(RadioVintage.inkSub)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text("已收听 " + RadioListenClock.text(RadioListenClock.shared.elapsed(ctx.date))
                     + " · " + RadioStore.formatLabel(station))
                    .font(.footnote)
                    .monospacedDigit()
                    .foregroundStyle(RadioVintage.inkSub)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
        }
    }

    private var subtitle: String {
        let state: String = live ? "正在播放" : "待播放"
        return state + " · " + RadioCategory.of(station)
    }

    private var nowTitle: String? {
        guard live, let t = player.radioNowTitle, !t.isEmpty else { return nil }
        return t
    }
}

/// FM 频率刻度卡：FM 频率 / MHz 头，刻度 + 针上白气泡，底部细轨（照图）
struct RadioDialCard: View {
    let station: RadioStation

    private var frac: CGFloat {
        let v: Double = min(max(RadioFreq.value(station.name) ?? 98, 87.5), 108)
        return CGFloat((v - 87.5) / 20.5)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2) {
            HStack(spacing: 7) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(RadioVintage.ink)
                Text("FM 频率")
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(RadioVintage.ink)
                Spacer()
                Text("MHz")
                    .font(.system(size: 14, weight: .medium))
                    .foregroundStyle(RadioVintage.inkSub)
            }
            RadioDialScale(freq: RadioFreq.value(station.name), onCream: true, showBubble: true)
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(RadioVintage.ink.opacity(0.14)).frame(height: 3)
                    Capsule().fill(RadioVintage.amberGradient)
                        .frame(width: max(g.size.width * frac, 3), height: 3)
                }
            }
            .frame(height: 3)
            .padding(.top, 4)
        }
        .padding(.horizontal, 20)
        .padding(.vertical, 16)
        .frame(maxWidth: .infinity, alignment: .leading)
        .radioGlass(28, tint: RadioVintage.creamGlassTint)
    }
}

/// 上一台 / 播放 / 下一台大清玻璃圆钮（照图 72 / 104 / 72）
struct RadioCreamTransport: View {
    let station: RadioStation
    @ObservedObject private var radio = RadioStore.shared
    @ObservedObject private var player = MusicPlayer.shared

    private var live: Bool { radio.station(for: player.current)?.id == station.id }
    private var on: Bool { live && player.playing }

    var body: some View {
        HStack(spacing: 0) {
            step("backward.end.fill", -1, label: "上一台")
            Spacer()
            playButton
            Spacer()
            step("forward.end.fill", 1, label: "下一台")
        }
        .padding(.horizontal, 22)
    }

    private func step(_ icon: String, _ d: Int, label: String) -> some View {
        Button { RadioToast.shared.showIf(RadioPlay.step(d, from: station)) } label: {
            Image(systemName: icon)
                .font(.system(size: 24, weight: .semibold))
                .foregroundStyle(RadioVintage.ink)
                .frame(width: 72, height: 72)
                .radioGlassCircle(tint: RadioVintage.creamGlassTint)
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
                    ProgressView().tint(RadioVintage.ink).controlSize(.large)
                } else {
                    Image(systemName: on ? "pause.fill" : "play.fill")
                        .font(.system(size: 38, weight: .bold))
                        .foregroundStyle(RadioVintage.ink)
                        .offset(x: on ? 0 : 3)
                }
            }
            .frame(width: 104, height: 104)
            .radioGlassCircle(tint: RadioVintage.creamGlassTint)
            .shadow(color: RadioVintage.brown.opacity(0.28), radius: 18, y: 6)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? "暂停" : "播放")
    }
}

/// 音量胶囊（照图：喇叭小 / 大两端，细轨白圆钮为系统滑杆）
struct RadioCreamVolume: View {
    var body: some View {
        HStack(spacing: 14) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(RadioVintage.ink)
            SystemVolumeSlider(tint: UIColor(RadioVintage.brown))
                .frame(height: 34)
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 17, weight: .semibold))
                .foregroundStyle(RadioVintage.ink)
        }
        .padding(.horizontal, 24)
        .frame(minHeight: 62)
        .radioGlassCapsule(tint: RadioVintage.creamGlassTint)
    }
}

/// 收藏 / 分享一整条分栏玻璃胶囊（照图：左收藏右分享，中间细分隔，各带小字）
struct RadioCreamFavShare: View {
    let station: RadioStation
    @ObservedObject private var radio = RadioStore.shared

    var body: some View {
        HStack(spacing: 0) {
            favButton
            Rectangle()
                .fill(RadioVintage.ink.opacity(0.18))
                .frame(width: 1, height: 36)
            shareButton
        }
        .frame(minHeight: 64)
        .radioGlassCapsule(tint: RadioVintage.creamGlassTint)
    }

    private var favButton: some View {
        let fav: Bool = radio.isFav(station.id)
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { radio.toggleFav(station.id) }
            RadioToast.shared.show(fav ? "已取消收藏" : "已收藏 \(station.name)")
        } label: {
            VStack(spacing: 2) {
                Label(fav ? "已收藏" : "收藏", systemImage: fav ? "heart.fill" : "heart")
                    .font(.system(size: 16, weight: .semibold))
                    .foregroundStyle(fav ? Color(red: 0.93, green: 0.25, blue: 0.32) : RadioVintage.ink)
                    .symbolEffect(.bounce, value: fav)
                Text(fav ? "已存入我的电台" : "存入我的电台")
                    .font(.caption)
                    .foregroundStyle(RadioVintage.inkSub)
            }
            .frame(maxWidth: .infinity, minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(fav ? "取消收藏" : "收藏")
    }

    @ViewBuilder private var shareButton: some View {
        if let u = URL(string: station.url) {
            ShareLink(item: u, subject: Text(station.name), message: Text(station.name)) {
                shareLabel.opacity(1)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("分享")
        } else {
            shareLabel.opacity(0.5)
        }
    }

    private var shareLabel: some View {
        VStack(spacing: 2) {
            Label("分享", systemImage: "square.and.arrow.up")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(RadioVintage.ink)
            Text("发送给朋友")
                .font(.caption)
                .foregroundStyle(RadioVintage.inkSub)
        }
        .frame(maxWidth: .infinity, minHeight: 64)
        .contentShape(Rectangle())
    }
}
