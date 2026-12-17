import SwiftUI

// MARK: - 1.23.374 电台播放页奶油部件（玻璃泡大封面 / 标题 / FM 刻度卡 / 大玻璃圆钮 / 音量 / 收藏分享）

/// 玻璃泡大封面：圆形封面 + 玻璃环 + 高光，底部 FM 胶囊（电平 + 频率，读不出频率显格式）
struct RadioCreamCover: View {
    let station: RadioStation
    let size: CGFloat
    @ObservedObject private var player = MusicPlayer.shared

    private var live: Bool { RadioStore.shared.station(for: player.current)?.id == station.id }

    var body: some View {
        ZStack(alignment: .bottom) {
            ZStack {
                RadioGlassSurface(shape: Circle(), tint: RadioVintage.creamGlassTint)
                coverFace
                    .padding(size * 0.035)
                Ellipse()
                    .fill(LinearGradient(colors: [Color.white.opacity(0.50), Color.white.opacity(0)],
                                         startPoint: .top, endPoint: .bottom))
                    .frame(width: size * 0.56, height: size * 0.26)
                    .offset(x: -size * 0.06, y: -size * 0.30)
                    .allowsHitTesting(false)
            }
            .frame(width: size, height: size)
            .shadow(color: RadioVintage.brown.opacity(0.28), radius: size * 0.09, y: size * 0.04)
            fmCapsule
                .offset(y: 14)
        }
        .padding(.bottom, 14)
    }

    @ViewBuilder private var coverFace: some View {
        if station.logo != nil {
            MusicCover(cover: station.logo, size: size * 0.93, corner: size * 0.465)
                .clipShape(Circle())
        } else {
            ZStack(alignment: .bottomLeading) {
                RadioSceneFill(name: station.name, width: size * 0.93, height: size * 0.93)
                Text(RadioArt.initial(station.name))
                    .font(.system(size: size * 0.34, weight: .heavy, design: .rounded))
                    .foregroundStyle(Color.white.opacity(0.94))
                    .shadow(color: Color.black.opacity(0.30), radius: size * 0.03, y: size * 0.01)
                    .frame(width: size * 0.93, height: size * 0.93)
            }
            .frame(width: size * 0.93, height: size * 0.93)
            .clipShape(Circle())
        }
    }

    private var fmCapsule: some View {
        HStack(spacing: 8) {
            RadioLevel(color: RadioVintage.amber, on: live && player.playing, bars: 4, height: 11)
            Text(RadioFreq.label(station) ?? RadioStore.formatLabel(station))
                .font(.subheadline.weight(.bold))
                .monospacedDigit()
                .foregroundStyle(RadioVintage.ink)
                .lineLimit(1)
        }
        .padding(.horizontal, 16)
        .frame(height: 36)
        .radioGlassCapsule(tint: RadioVintage.creamGlassTint)
    }
}

/// 台名 + FM 芯片 / 正在播放·分类·格式 / 当前歌名 / 已收听
struct RadioCreamTitle: View {
    let station: RadioStation
    @ObservedObject private var player = MusicPlayer.shared

    private var live: Bool { RadioStore.shared.station(for: player.current)?.id == station.id }

    var body: some View {
        VStack(spacing: 8) {
            HStack(spacing: 8) {
                Text(station.name)
                    .font(.system(size: 28, weight: .heavy))
                    .foregroundStyle(RadioVintage.ink)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.7)
                if let f = RadioFreq.label(station) {
                    Text(f)
                        .font(.caption.weight(.bold))
                        .monospacedDigit()
                        .foregroundStyle(RadioVintage.ink)
                        .padding(.horizontal, 9)
                        .padding(.vertical, 4)
                        .background { Capsule().fill(RadioVintage.amberGradient) }
                        .fixedSize()
                }
            }
            Text(subtitle)
                .font(.subheadline)
                .foregroundStyle(RadioVintage.inkSub)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            if let now = nowTitle {
                Text(now)
                    .font(.subheadline.weight(.semibold))
                    .foregroundStyle(RadioVintage.brown)
                    .lineLimit(1)
                    .minimumScaleFactor(0.8)
            }
            HStack(spacing: 10) {
                if live { RadioLivePill(small: true) }
                TimelineView(.periodic(from: .now, by: 1)) { ctx in
                    Text("已收听 " + RadioListenClock.text(RadioListenClock.shared.elapsed(ctx.date)))
                        .font(.footnote)
                        .monospacedDigit()
                        .foregroundStyle(RadioVintage.inkSub)
                }
            }
        }
        .frame(maxWidth: .infinity)
    }

    private var subtitle: String {
        let state: String = live ? "正在播放" : "待播放"
        return state + " · " + RadioCategory.of(station) + " · " + RadioStore.formatLabel(station)
    }

    private var nowTitle: String? {
        guard live, let t = player.radioNowTitle, !t.isEmpty else { return nil }
        return t
    }
}

/// FM 频率刻度卡（针上气泡）
struct RadioDialCard: View {
    let station: RadioStation

    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            HStack {
                Text("FM")
                    .font(.caption.weight(.heavy))
                    .kerning(1.5)
                    .foregroundStyle(RadioVintage.inkSub)
                Spacer()
                Text(RadioFreq.label(station) ?? "—")
                    .font(.caption.weight(.bold))
                    .monospacedDigit()
                    .foregroundStyle(RadioVintage.brown)
            }
            RadioDialScale(freq: RadioFreq.value(station.name), onCream: true, showBubble: true)
        }
        .padding(.horizontal, 18)
        .padding(.vertical, 12)
        .frame(maxWidth: .infinity, alignment: .leading)
        .radioGlass(24, tint: RadioVintage.creamGlassTint)
    }
}

/// 上一台 / 播放 / 下一台大玻璃圆钮
struct RadioCreamTransport: View {
    let station: RadioStation
    @ObservedObject private var radio = RadioStore.shared
    @ObservedObject private var player = MusicPlayer.shared

    private var live: Bool { radio.station(for: player.current)?.id == station.id }
    private var on: Bool { live && player.playing }

    var body: some View {
        HStack(spacing: 0) {
            step("backward.fill", -1, label: "上一台")
            Spacer()
            playButton
            Spacer()
            step("forward.fill", 1, label: "下一台")
        }
        .padding(.horizontal, 28)
    }

    private func step(_ icon: String, _ d: Int, label: String) -> some View {
        Button { RadioToast.shared.showIf(RadioPlay.step(d, from: station)) } label: {
            Image(systemName: icon)
                .font(.system(size: 21, weight: .semibold))
                .foregroundStyle(RadioVintage.ink)
                .frame(width: 64, height: 64)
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
                        .font(.system(size: 34, weight: .bold))
                        .foregroundStyle(RadioVintage.ink)
                        .offset(x: on ? 0 : 3)
                }
            }
            .frame(width: 88, height: 88)
            .radioGlassCircle(tint: RadioVintage.amber.opacity(0.30))
            .shadow(color: RadioVintage.amber.opacity(0.45), radius: 18, y: 6)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(on ? "暂停" : "播放")
    }
}

/// 音量胶囊
struct RadioCreamVolume: View {
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "speaker.fill").foregroundStyle(RadioVintage.inkSub)
            SystemVolumeSlider(tint: UIColor(RadioVintage.brown))
                .frame(height: 34)
            Image(systemName: "speaker.wave.3.fill").foregroundStyle(RadioVintage.inkSub)
        }
        .padding(.horizontal, 22)
        .frame(minHeight: 58)
        .radioGlassCapsule(tint: RadioVintage.creamGlassTint)
    }
}

/// 收藏 / 分享分栏胶囊
struct RadioCreamFavShare: View {
    let station: RadioStation
    @ObservedObject private var radio = RadioStore.shared

    var body: some View {
        HStack(spacing: 12) {
            favButton
            shareButton
        }
    }

    private var favButton: some View {
        let fav: Bool = radio.isFav(station.id)
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { radio.toggleFav(station.id) }
            RadioToast.shared.show(fav ? "已取消收藏" : "已收藏 \(station.name)")
        } label: {
            Label(fav ? "已收藏" : "收藏", systemImage: fav ? "heart.fill" : "heart")
                .font(.headline)
                .foregroundStyle(fav ? Color(red: 0.93, green: 0.25, blue: 0.32) : RadioVintage.ink)
                .symbolEffect(.bounce, value: fav)
                .frame(maxWidth: .infinity, minHeight: 54)
                .radioGlassCapsule(tint: RadioVintage.creamGlassTint)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(fav ? "取消收藏" : "收藏")
    }

    @ViewBuilder private var shareButton: some View {
        if let u = URL(string: station.url) {
            ShareLink(item: u, subject: Text(station.name), message: Text(station.name)) {
                Label("分享", systemImage: "square.and.arrow.up")
                    .font(.headline)
                    .foregroundStyle(RadioVintage.ink)
                    .frame(maxWidth: .infinity, minHeight: 54)
                    .radioGlassCapsule(tint: RadioVintage.creamGlassTint)
                    .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("分享")
        } else {
            Label("分享", systemImage: "square.and.arrow.up")
                .font(.headline)
                .foregroundStyle(RadioVintage.inkSub)
                .frame(maxWidth: .infinity, minHeight: 54)
                .radioGlassCapsule(tint: RadioVintage.creamGlassTint)
                .opacity(0.5)
        }
    }
}
