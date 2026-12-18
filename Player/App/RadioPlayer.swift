import SwiftUI

// MARK: - 电台播放页（正在播放大卡封面 / 台名点进来）
// 1.23.394 复刻定版图：奶油暖光底分早 / 中 / 晚（RadioDaypart，与主页一致，不加问候语），顶栏返回 /
// 红点正在收听 + LIVE·FM 直播 / AirPlay / ⋯ 菜单（睡眠定时 / 收藏 / 分享），厚玻璃泡大封面 + 深色 FM 胶囊 +
// 页码点，台名 + FM 描边芯片 / 正在播放·分类 / 当前歌名或已收听，FM 频率刻度卡，上一台 / 播放 / 下一台
// 大清玻璃圆钮，音量胶囊，收藏 / 分享一整条分栏胶囊；iPad 两栏同步（右栏加快速切台）。
// 功能不变，不加图中底部菜单；下拉或点返回收起。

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
                RadioCreamBackground()
                if let s = station {
                    content(s, size: size)
                } else {
                    Text("还没有电台").foregroundStyle(RadioVintage.inkSub)
                }
            }
        }
        .offset(y: drag)
        .sheet(isPresented: $showSleep) { RadioSleepSheet() }
        .radioToastHost()
        .environment(\.colorScheme, .light)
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

    @ViewBuilder private func content(_ s: RadioStation, size: CGSize) -> some View {
        let split: Bool = size.width >= 820 && size.width > size.height * 0.95
        VStack(spacing: 0) {
            topBar(s)
                .contentShape(Rectangle())
                .gesture(dismissDrag)
            if split {
                splitLayout(s, size: size)
            } else {
                stackLayout(s, size: size)
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }

    // MARK: 顶栏：返回 / 正在收听 / AirPlay / ⋯

    private func topBar(_ s: RadioStation) -> some View {
        ZStack {
            VStack(spacing: 2) {
                HStack(spacing: 6) {
                    Circle().fill(Color(red: 0.93, green: 0.25, blue: 0.32)).frame(width: 7, height: 7)
                    Text("正在收听")
                        .font(.system(size: 16, weight: .semibold))
                        .foregroundStyle(RadioVintage.ink)
                }
                Text("LIVE · FM 直播")
                    .font(.system(size: 11, weight: .medium))
                    .kerning(1)
                    .foregroundStyle(RadioVintage.inkSub)
            }
            HStack(spacing: 10) {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 16, weight: .bold))
                        .foregroundStyle(RadioVintage.ink)
                        .frame(width: 44, height: 44)
                        .radioGlassCircle(tint: RadioVintage.creamGlassTint)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回")
                Spacer()
                airplayButton
                moreMenu(s)
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 6)
        .padding(.bottom, 4)
    }

    private var airplayButton: some View {
        ZStack {
            Image(systemName: "airplayaudio")
                .font(.system(size: 16, weight: .semibold))
                .foregroundStyle(RadioVintage.ink)
                .frame(width: 44, height: 44)
                .radioGlassCircle(tint: RadioVintage.creamGlassTint)
            RoutePickerButton(tint: .clear)
                .frame(width: 44, height: 44)
                .opacity(0.02)
        }
        .accessibilityLabel("AirPlay")
    }

    private func moreMenu(_ s: RadioStation) -> some View {
        let fav: Bool = radio.isFav(s.id)
        return LockedMenu {
            Button { showSleep = true } label: {
                Label(sleepTitle, systemImage: player.sleepAt == nil ? "moon" : "moon.fill")
            }
            Button {
                radio.toggleFav(s.id)
                RadioToast.shared.show(fav ? "已取消收藏" : "已收藏 \(s.name)")
            } label: {
                Label(fav ? "取消收藏" : "收藏", systemImage: fav ? "heart.slash" : "heart")
            }
            if let u = URL(string: s.url) {
                ShareLink(item: u, subject: Text(s.name), message: Text(s.name)) {
                    Label("分享", systemImage: "square.and.arrow.up")
                }
            }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 16, weight: .bold))
                .foregroundStyle(RadioVintage.ink)
                .frame(width: 44, height: 44)
                .radioGlassCircle(tint: RadioVintage.creamGlassTint)
                .contentShape(Circle())
        }
        .accessibilityLabel("更多操作")
    }

    private var sleepTitle: String {
        guard let end = player.sleepAt else { return "睡眠定时" }
        return "睡眠定时 · " + RadioListenClock.text(max(end.timeIntervalSinceNow, 0))
    }

    // MARK: 一栏（手机 / 窄屏）

    private func stackLayout(_ s: RadioStation, size: CGSize) -> some View {
        let colW: CGFloat = min(size.width * 0.88, 520)
        let cover: CGFloat = min(size.width * 0.68, size.height * 0.33, 320)
        return ScrollView(.vertical, showsIndicators: false) {
            VStack(spacing: 16) {
                RadioCreamCover(station: s, size: cover)
                    .padding(.top, 8)
                RadioPlayerDots()
                RadioCreamTitle(station: s)
                RadioDialCard(station: s)
                RadioCreamTransport(station: s)
                RadioCreamVolume()
                RadioCreamFavShare(station: s)
            }
            .frame(width: colW)
            .frame(maxWidth: .infinity)
            .padding(.bottom, 28)
        }
    }

    // MARK: 两栏（iPad 宽）

    private func splitLayout(_ s: RadioStation, size: CGSize) -> some View {
        let total: CGFloat = min(size.width - 64, 1080)
        let left: CGFloat = total * 0.46
        let right: CGFloat = total - left - 48
        let cover: CGFloat = min(left - 20, size.height * 0.52, 440)
        return HStack(alignment: .center, spacing: 48) {
            VStack(spacing: 18) {
                RadioCreamCover(station: s, size: cover)
                RadioPlayerDots()
                RadioCreamTitle(station: s)
            }
            .frame(width: left)
            ScrollView(.vertical, showsIndicators: false) {
                VStack(spacing: 20) {
                    RadioDialCard(station: s)
                    RadioCreamTransport(station: s)
                    RadioCreamVolume()
                    RadioCreamFavShare(station: s)
                    RadioQuickSwitch(current: s.id)
                }
                .padding(.vertical, 24)
            }
            .frame(width: right)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 快速切台：一排小台标，当前台琥珀框；换台时滚到中间（iPad 两栏）
struct RadioQuickSwitch: View {
    let current: UUID
    @ObservedObject private var radio = RadioStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("快速切台").font(.headline).foregroundStyle(RadioVintage.inkSub)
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
                        RoundedRectangle(cornerRadius: 17, style: .continuous)
                            .stroke(RadioVintage.amber, lineWidth: 3)
                    }
                }
        }
        .buttonStyle(.plain)
        .id(s.id)
        .accessibilityLabel(s.name)
    }
}
