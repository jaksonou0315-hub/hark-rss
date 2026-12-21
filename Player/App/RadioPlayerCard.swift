import SwiftUI

// MARK: - 1.23.394 电台播放页复刻定版图部件（玻璃泡大封面 / 页码点 / 标题 / FM 刻度卡 / 大玻璃圆钮 / 音量 / 收藏分享）
// 比例照图（393 屏宽）：玻璃泡厚清玻璃环，FM 深色胶囊压泡底；台名 27 粗体 + FM 描边芯片；
// 刻度卡 / 音量 / 收藏分享约 88% 屏宽圆角玻璃；上一台 / 下一台 72、播放 104 清玻璃圆钮。
// 447 一屏适配：各部件带 fit 缩放（RadioPlayerView 按屏宽/屏高算，393x852 时约 0.82），
// 尺寸/字号/间距同乘 fit，封面单独按屏宽 60% 与可用高 33.5% 取小，整页不滚动一屏看全。
// 460 fit 再乘 0.88（393 时约 0.72）：台名约 19.5、上一台/下一台约 52、播放约 75、
// 刻度卡/音量/收藏分享高约 87/45/46；小屏视觉不足 44 的钮 hit44 动态补。

/// 玻璃泡大封面：厚透明清玻璃环 + 圆形封面 + 高光，底部深色 FM 胶囊（电平 + 频率 MHz，读不出频率显格式）
struct RadioCreamCover: View {
    let station: RadioStation
    let size: CGFloat
    var fit: CGFloat = 1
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
                // 523 泡环双层玻璃高光：外环内侧第二道亮边 + 左上弧光
                Circle()
                    .stroke(LinearGradient(colors: [Color.white.opacity(0.95), Color.white.opacity(0.10),
                                                    RadioVintage.amberLight.opacity(0.55)],
                                           startPoint: .topLeading, endPoint: .bottomTrailing),
                            lineWidth: size * 0.008)
                    .padding(size * 0.035)
                Circle()
                    .trim(from: 0.58, to: 0.92)
                    .stroke(Color.white.opacity(0.75), style: StrokeStyle(lineWidth: size * 0.010, lineCap: .round))
                    .rotationEffect(.degrees(-38))
                    .padding(size * 0.018)
                    .allowsHitTesting(false)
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
                .offset(y: 16 * fit)
        }
        .padding(.bottom, 16 * fit)
    }

    @ViewBuilder private var coverFace: some View {
        // 523 照预览：玻璃泡内是复古收音机图（现有资产 BgImages467.radio），
        // 图宽约泡径72%、高约泡径52%居中（预览量测收音机约62%泡宽，资产含场景故略放大裁切），
        // 不再电台 logo 填圆；台标只作右下小徽标保留识别。
        let faceW: CGFloat = size * 0.72
        let faceH: CGFloat = size * 0.52
        ZStack(alignment: .bottomTrailing) {
            if let ui = BgImages467.radio {
                Image(uiImage: ui)
                    .resizable()
                    .scaledToFill()
                    .frame(width: faceW, height: faceH)
                    .clipped()
            } else {
                RadioSceneFill(name: station.name, width: faceW, height: faceH)
            }
            if station.logo != nil {
                MusicCover(cover: station.logo, size: size * 0.16, corner: size * 0.045)
                    .overlay { RoundedRectangle(cornerRadius: size * 0.045, style: .continuous)
                        .stroke(Color.white.opacity(0.85), lineWidth: 1) }
                    .shadow(color: RadioVintage.brown.opacity(0.35), radius: size * 0.02, y: size * 0.01)
                    .offset(x: size * 0.03, y: size * 0.03)
            }
        }
        .frame(width: faceW, height: faceH)
        .clipShape(RoundedRectangle(cornerRadius: size * 0.07, style: .continuous))
        .overlay { RoundedRectangle(cornerRadius: size * 0.07, style: .continuous)
            .stroke(Color.white.opacity(0.35), lineWidth: 1) }
        .shadow(color: RadioVintage.brown.opacity(0.38), radius: size * 0.05, y: size * 0.025)
    }

    private var fmCapsule: some View {
        HStack(spacing: 8 * fit) {
            RadioLevel(color: .white, on: live && player.playing, bars: 4, height: 11 * fit)
            Text(fmText)
                .font(.system(size: 15 * fit, weight: .bold))
                .monospacedDigit()
                .foregroundStyle(Color.white)
                .lineLimit(1)
        }
        .padding(.horizontal, 16 * fit)
        .frame(height: 36 * fit)
        .background {
            Capsule().fill(RadioVintage.brown.opacity(0.62))
            RadioGlassSurface(shape: Capsule(), tint: RadioVintage.brown.opacity(0.25), interactive: true)
        }
    }

    private var fmText: String {
        if let v = RadioFreq.value(station.name) { return "FM " + RadioFreq.text(v) + " MHz" }
        return RadioStore.formatLabel(station)
    }
}

/// 玻璃泡下页码点（照图：一长两圆，静态指示）
struct RadioPlayerDots: View {
    var fit: CGFloat = 1
    var body: some View {
        HStack(spacing: 6 * fit) {
            Capsule().fill(RadioVintage.cream).frame(width: 16 * fit, height: 5 * fit)
            Circle().fill(RadioVintage.cream.opacity(0.35)).frame(width: 5 * fit, height: 5 * fit)
            Circle().fill(RadioVintage.cream.opacity(0.35)).frame(width: 5 * fit, height: 5 * fit)
        }
        .accessibilityHidden(true)
    }
}

/// 台名 + FM 描边芯片 / 正在播放·分类 / 当前歌名或已收听（真实数据，不写假主持人）
struct RadioCreamTitle: View {
    let station: RadioStation
    var fit: CGFloat = 1
    @ObservedObject private var player = MusicPlayer.shared

    private var live: Bool { RadioStore.shared.station(for: player.current)?.id == station.id }

    var body: some View {
        VStack(spacing: 7 * fit) {
            HStack(spacing: 9 * fit) {
                Text(station.name)
                    .font(.system(size: 27 * fit, weight: .heavy))
                    .foregroundStyle(RadioVintage.cream)
                    .multilineTextAlignment(.center)
                    .lineLimit(2)
                    .minimumScaleFactor(0.65)
                if let f = RadioFreq.label(station) {
                    HStack(spacing: 4 * fit) {
                        Circle().fill(RadioVintage.cream).frame(width: 5 * fit, height: 5 * fit)
                        Text(f)
                            .font(.system(size: 12 * fit, weight: .bold))
                            .monospacedDigit()
                            .foregroundStyle(RadioVintage.cream)
                    }
                    .padding(.horizontal, 9 * fit)
                    .padding(.vertical, 4 * fit)
                    .background { Capsule().fill(Color.white.opacity(0.14)); Capsule().stroke(RadioVintage.cream.opacity(0.35), lineWidth: 1) }
                    .fixedSize()
                }
            }
            Text(subtitle)
                .font(.system(size: 15 * fit, weight: .medium))
                .foregroundStyle(RadioVintage.cream)
                .lineLimit(1)
                .minimumScaleFactor(0.8)
            thirdLine
        }
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var thirdLine: some View {
        if let now = nowTitle {
            Text(now)
                .font(.system(size: 13 * fit))
                .foregroundStyle(Color.white.opacity(0.65))
                .lineLimit(1)
                .minimumScaleFactor(0.8)
        } else {
            TimelineView(.periodic(from: .now, by: 1)) { ctx in
                Text("已收听 " + RadioListenClock.text(RadioListenClock.shared.elapsed(ctx.date))
                     + " · " + RadioStore.formatLabel(station))
                    .font(.system(size: 13 * fit))
                    .monospacedDigit()
                    .foregroundStyle(Color.white.opacity(0.65))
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
    var fit: CGFloat = 1

    private var frac: CGFloat {
        let v: Double = min(max(RadioFreq.value(station.name) ?? 98, 87.5), 108)
        return CGFloat((v - 87.5) / 20.5)
    }

    var body: some View {
        VStack(alignment: .leading, spacing: 2 * fit) {
            HStack(spacing: 7 * fit) {
                Image(systemName: "dot.radiowaves.left.and.right")
                    .font(.system(size: 14 * fit, weight: .semibold))
                    .foregroundStyle(RadioVintage.cream)
                Text("FM 频率")
                    .font(.system(size: 15 * fit, weight: .semibold))
                    .foregroundStyle(RadioVintage.cream)
                Spacer()
                Text("MHz")
                    .font(.system(size: 14 * fit, weight: .medium))
                    .foregroundStyle(Color.white.opacity(0.65))
            }
            RadioDialScale(freq: RadioFreq.value(station.name), onCream: false, showBubble: true, scale: fit)   // 674 深背景刻度奶油字
            GeometryReader { g in
                ZStack(alignment: .leading) {
                    Capsule().fill(Color.white.opacity(0.18)).frame(height: max(3 * fit, 2))
                    Capsule().fill(RadioVintage.amberGradient)
                        .frame(width: max(g.size.width * frac, 3), height: max(3 * fit, 2))
                }
            }
            .frame(height: max(3 * fit, 2))
            .padding(.top, 4 * fit)
        }
        .padding(.horizontal, 20 * fit)
        .padding(.vertical, 16 * fit)
        .frame(maxWidth: .infinity, alignment: .leading)
        .radioGlass(28 * fit, tint: RadioVintage.creamGlassTint)
    }
}

/// 上一台 / 播放 / 下一台大清玻璃圆钮（照图 72 / 104 / 72）
struct RadioCreamTransport: View {
    let station: RadioStation
    var fit: CGFloat = 1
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
        .padding(.horizontal, 22 * fit)
    }

    private func step(_ icon: String, _ d: Int, label: String) -> some View {
        Button { RadioToast.shared.showIf(RadioPlay.step(d, from: station)) } label: {
            Image(systemName: icon)
                .font(.system(size: 24 * fit, weight: .semibold))
                .foregroundStyle(RadioVintage.cream)
                .frame(width: 72 * fit, height: 72 * fit)
                .radioGlassCircle(tint: RadioVintage.creamGlassTint)
                .overlay { Circle().stroke(Color.white.opacity(0.55), lineWidth: 1).padding(5 * fit) }
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .hit44(max(0, (44 - 72 * fit) / 2))
        .accessibilityLabel(label)
    }

    private var playButton: some View {
        Button {
            if live { player.toggle() } else { RadioToast.shared.showIf(RadioPlay.play(station)) }
        } label: {
            ZStack {
                if live && player.loading {
                    ProgressView().tint(RadioVintage.cream).controlSize(.large)
                } else {
                    Image(systemName: on ? "pause.fill" : "play.fill")
                        .font(.system(size: 38 * fit, weight: .bold))
                        .foregroundStyle(RadioVintage.cream)
                        .offset(x: on ? 0 : 3 * fit)
                }
            }
            .frame(width: 104 * fit, height: 104 * fit)
            .radioGlassCircle(tint: RadioVintage.creamGlassTint)
            .overlay { Circle().stroke(Color.white.opacity(0.65), lineWidth: 1.2).padding(6 * fit) }
            .overlay { Circle().stroke(RadioVintage.amberLight.opacity(0.45), lineWidth: 1).padding(11 * fit) }
            .shadow(color: RadioVintage.brown.opacity(0.28), radius: 18 * fit, y: 6 * fit)
            .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .hit44(max(0, (44 - 104 * fit) / 2))
        .accessibilityLabel(on ? "暂停" : "播放")
    }
}

/// 音量胶囊（照图：喇叭小 / 大两端，细轨白圆钮为系统滑杆）
struct RadioCreamVolume: View {
    var fit: CGFloat = 1
    var body: some View {
        HStack(spacing: 14 * fit) {
            Image(systemName: "speaker.fill")
                .font(.system(size: 15 * fit, weight: .semibold))
                .foregroundStyle(RadioVintage.cream)
            SystemVolumeSlider(tint: UIColor(RadioVintage.amber))
                .frame(height: 34 * fit)
            Image(systemName: "speaker.wave.3.fill")
                .font(.system(size: 17 * fit, weight: .semibold))
                .foregroundStyle(RadioVintage.cream)
        }
        .padding(.horizontal, 24 * fit)
        .frame(minHeight: 62 * fit)
        .radioGlassCapsule(tint: RadioVintage.creamGlassTint)
    }
}

/// 收藏 / 分享一整条分栏玻璃胶囊（照图：左收藏右分享，中间细分隔，各带小字）
struct RadioCreamFavShare: View {
    let station: RadioStation
    var fit: CGFloat = 1
    @ObservedObject private var radio = RadioStore.shared

    var body: some View {
        HStack(spacing: 0) {
            favButton
            Rectangle()
                .fill(Color.white.opacity(0.18))
                .frame(width: 1, height: 36 * fit)
            shareButton
        }
        .frame(minHeight: 64 * fit)
        .radioGlassCapsule(tint: RadioVintage.creamGlassTint)
    }

    private var favButton: some View {
        let fav: Bool = radio.isFav(station.id)
        return Button {
            withAnimation(.spring(response: 0.3, dampingFraction: 0.6)) { radio.toggleFav(station.id) }
            RadioToast.shared.show(fav ? "已取消收藏" : "已收藏 \(station.name)")
        } label: {
            VStack(spacing: 2 * fit) {
                Label(fav ? "已收藏" : "收藏", systemImage: fav ? "heart.fill" : "heart")
                    .font(.system(size: 16 * fit, weight: .semibold))
                    .foregroundStyle(fav ? Color(red: 0.93, green: 0.25, blue: 0.32) : RadioVintage.cream)
                    .symbolEffect(.bounce, value: fav)
                Text(fav ? "已存入我的电台" : "存入我的电台")
                    .font(.system(size: 12 * fit))
                    .foregroundStyle(Color.white.opacity(0.65))
            }
            .frame(maxWidth: .infinity, minHeight: 64 * fit)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .hit44(max(0, (44 - 64 * fit) / 2))
        .accessibilityLabel(fav ? "取消收藏" : "收藏")
    }

    @ViewBuilder private var shareButton: some View {
        if let u = URL(string: station.url) {
            ShareLink(item: u, subject: Text(station.name), message: Text(station.name)) {
                shareLabel.opacity(1)
            }
            .buttonStyle(.plain)
            .hit44(max(0, (44 - 64 * fit) / 2))
            .accessibilityLabel("分享")
        } else {
            shareLabel.opacity(0.5)
        }
    }

    private var shareLabel: some View {
        VStack(spacing: 2 * fit) {
            Label("分享", systemImage: "square.and.arrow.up")
                .font(.system(size: 16 * fit, weight: .semibold))
                .foregroundStyle(RadioVintage.cream)
            Text("发送给朋友")
                .font(.system(size: 12 * fit))
                .foregroundStyle(Color.white.opacity(0.65))
        }
        .frame(maxWidth: .infinity, minHeight: 64 * fit)
        .contentShape(Rectangle())
    }
}
