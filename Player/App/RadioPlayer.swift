import SwiftUI

// MARK: - 电台播放页（正在播放大卡封面 / 台名点进来）
// 1.23.394 复刻定版图：奶油暖光底分早 / 中 / 晚（RadioDaypart，与主页一致，不加问候语），顶栏返回 /
// 红点正在收听 + LIVE·FM 直播 / AirPlay / ⋯ 菜单（睡眠定时 / 收藏 / 分享），厚玻璃泡大封面 + 深色 FM 胶囊 +
// 页码点，台名 + FM 描边芯片 / 正在播放·分类 / 当前歌名或已收听，FM 频率刻度卡，上一台 / 播放 / 下一台
// 大清玻璃圆钮，音量胶囊，收藏 / 分享一整条分栏胶囊；iPad 两栏同步（右栏加快速切台）。
// 功能不变，不加图中底部菜单；下拉或点返回收起。
// 447 一屏适配：不再滚动，按屏宽/屏高算 fit 同乘封面玻璃泡、台名、FM 刻度卡、控制键、音量、
// 收藏分享的尺寸/字号/间距（393x852 基准 fit 约 0.82、封面约 60% 屏宽），小屏保 44pt 触控、
// iPad 放大到 1.15；背景早中晚复古奶油与台标原色不变，玻璃仍在内容之下。
// 460 全 UI 收一档：算出的 fit 与封面再同乘 0.88（手机）/ 0.90（iPad 两栏），
// 393 时 fit≈0.72、封面≈208（53% 屏宽），整页只会更宽松、一屏不破；
// 控制键视觉随 fit 缩，小屏不足 44 时 hit44 动态补触控（见 RadioPlayerCard）。

struct RadioPlayerView: View {
    @ObservedObject private var radio = RadioStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @Environment(\.dismiss) private var dismiss
    @State private var drag: CGFloat = 0
    @State private var showSleep = false
    @State private var showMenu556 = false   // 1.23.556 播放页 ⋯ 改底部弹窗

    /// 正在放的台；没放就显示首页电台 / 第一个
    private var station: RadioStation? { RadioAccent.station }

    var body: some View {
        GeometryReader { geo in
            let size: CGSize = geo.size
            ZStack {
                RadioBackground()   // 674 与各页同一收音机背景（原奶油早中晚删）
                if let s = station {
                    content(s, size: size)
                    if showMenu556 {
                        RadioPlayerSheet556(station: s, fav: radio.isFav(s.id),
                                            sleepValue: sleepValue556,
                                            onSleep: {
                                                closeMenu556()
                                                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                                                    showSleep = true
                                                }
                                            },
                                            onFav: {
                                                let fav: Bool = radio.isFav(s.id)
                                                radio.toggleFav(s.id)
                                                RadioToast.shared.show(fav ? "已取消收藏" : "已收藏 \(s.name)")
                                                closeMenu556()
                                            },
                                            onClose: { closeMenu556() })
                    }
                } else {
                    // 661 空状态出口：返回钮 + 下滑收起（原只有文字、fullScreenCover 无系统关闭是死路）
                    VStack(spacing: 14) {
                        Image(systemName: "radio").font(.system(size: 40)).foregroundStyle(Color.white.opacity(0.65))
                        Text("还没有电台").foregroundStyle(Color.white.opacity(0.65))
                        Button("返回") { dismiss() }.glassButton(prominent: true)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .contentShape(Rectangle())
                    .gesture(dismissDrag)
                }
            }
        }
        .offset(y: drag)
        .sheet(isPresented: $showSleep) { RadioSleepSheet() }
        .radioToastHost()
        .environment(\.colorScheme, .dark)   // 674 深背景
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
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(RadioVintage.cream)
                }
                Text("LIVE · FM 直播")
                    .font(.system(size: 11, weight: .medium))
                    .kerning(1)
                    .foregroundStyle(Color.white.opacity(0.65))
            }
            HStack(spacing: 8) {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(RadioVintage.cream)
                        .frame(width: 39, height: 39)
                        .radioGlassCircle(tint: RadioVintage.creamGlassTint)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .hit44(3)
                .accessibilityLabel("返回")
                Spacer()
                airplayButton
                moreMenu(s)
            }
        }
        .padding(.horizontal, 16)   // 626 左右统一16
        .padding(.top, 6)   // 626 安全区顶+6
        .padding(.bottom, 3)
    }

    private var airplayButton: some View {
        ZStack {
            Image(systemName: "airplayaudio")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(RadioVintage.cream)
                .frame(width: 39, height: 39)
                .radioGlassCircle(tint: RadioVintage.creamGlassTint)
            RoutePickerButton(tint: .clear)
                .frame(width: 39, height: 39)
                .opacity(0.02)
        }
        .hit44(3)
        .accessibilityLabel("AirPlay")
    }

    /// 1.23.556 ⋯ 改底部弹窗（收藏 / 睡眠定时 / 分享，功能不变）
    private func moreMenu(_ s: RadioStation) -> some View {
        Button {
            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { showMenu556 = true }
        } label: {
            Image(systemName: "ellipsis")
                .font(.system(size: 15, weight: .bold))
                .foregroundStyle(RadioVintage.cream)
                .frame(width: 39, height: 39)
                .radioGlassCircle(tint: RadioVintage.creamGlassTint)
                .contentShape(Circle())
        }
        .buttonStyle(.plain)
        .hit44(3)
        .accessibilityLabel("更多操作")
    }

    private func closeMenu556() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { showMenu556 = false }
    }

    /// 睡眠定时剩余（弹窗行右值；没开为空）
    private var sleepValue556: String {
        guard let end = player.sleepAt else { return "" }
        return "剩 " + RadioListenClock.text(max(end.timeIntervalSinceNow, 0))
    }

    // MARK: 一栏（手机 / 窄屏）

    private func stackLayout(_ s: RadioStation, size: CGSize) -> some View {
        // 一屏预算（fit=1）：封面底垫 16 + 页码点 5 + 标题 84（另预留台名第二行 32）+ 刻度卡 121
        // + 控制键 104 + 音量 62 + 收藏分享 64 + 六段间距 66 + 上下垫 12 = 566，取 572 留余量。
        // 顶栏固定 54（44 触控 + 上下垫）；size 为安全区尺寸（393x852 时约 393x759）。
        let colW: CGFloat = min(size.width * 0.88, size.width >= 700 ? 560 : 520)
        let availH: CGFloat = max(size.height - 54, 320)
        let coverCap: CGFloat = min(size.width * 0.64, availH * 0.36, 340)   // 522 预览玻璃泡约 64% 屏宽
        var fit: CGFloat = min(max((availH - coverCap) / 572, 0.72), 1.15, colW / 300)
        var cover: CGFloat = min(coverCap, availH - 572 * fit)
        if cover < 120 {
            cover = 120
            fit = max((availH - cover) / 572, 0.5)
        }
        fit = min(fit, 0.92)   // 522 撤 460 收一档，比例回预览；一屏预算仍由上面公式保
        let gap: CGFloat = 11 * fit
        return VStack(spacing: 0) {
            Spacer(minLength: 0)
            RadioCreamCover(station: s, size: cover, fit: fit)
                .padding(.bottom, gap)
            RadioPlayerDots(fit: fit)
                .padding(.bottom, gap)
            RadioCreamTitle(station: s, fit: fit)
                .padding(.bottom, gap)
            RadioDialCard(station: s, fit: fit)
                .padding(.bottom, gap)
            RadioCreamTransport(station: s, fit: fit)
                .padding(.bottom, gap)
            RadioCreamVolume(fit: fit)
                .padding(.bottom, gap)
            RadioCreamFavShare(station: s, fit: fit)
            Spacer(minLength: 0)
        }
        .frame(width: colW)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .padding(.top, 2 * fit)
        .padding(.bottom, 10 * fit)
    }

    // MARK: 两栏（iPad 宽）

    private func splitLayout(_ s: RadioStation, size: CGSize) -> some View {
        // 两栏同样一屏不滚动：右栏预算（fit=1）刻度卡 121 + 控制键 104 + 音量 62 + 收藏分享 64
        // + 快速切台 112 + 四段间距 56 + 上下垫 24 = 543；左栏封面 + 165（含台名第二行预留）。
        let total: CGFloat = min(size.width - 64, 1080)
        let left: CGFloat = total * 0.46
        let right: CGFloat = total - left - 48
        let availH: CGFloat = max(size.height - 54, 320)
        let cover: CGFloat = min(left - 20, availH * 0.50, 400) * 0.90   // 460 收一档
        let fit: CGFloat = min(1.15, availH / 543, right / 300, max((availH - cover) / 165, 0.5)) * 0.90
        let gap: CGFloat = 14 * fit
        return HStack(alignment: .center, spacing: 42) {
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                RadioCreamCover(station: s, size: cover, fit: fit)
                    .padding(.bottom, gap)
                RadioPlayerDots(fit: fit)
                    .padding(.bottom, gap)
                RadioCreamTitle(station: s, fit: fit)
                Spacer(minLength: 0)
            }
            .frame(width: left)
            VStack(spacing: 0) {
                Spacer(minLength: 0)
                RadioDialCard(station: s, fit: fit)
                    .padding(.bottom, gap)
                RadioCreamTransport(station: s, fit: fit)
                    .padding(.bottom, gap)
                RadioCreamVolume(fit: fit)
                    .padding(.bottom, gap)
                RadioCreamFavShare(station: s, fit: fit)
                    .padding(.bottom, gap)
                RadioQuickSwitch(current: s.id, fit: fit)
                Spacer(minLength: 0)
            }
            .frame(width: right)
            .padding(.vertical, 12 * fit)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
    }
}

/// 快速切台：一排小台标，当前台琥珀框；换台时滚到中间（iPad 两栏）
struct RadioQuickSwitch: View {
    let current: UUID
    var fit: CGFloat = 1
    @ObservedObject private var radio = RadioStore.shared

    var body: some View {
        VStack(alignment: .leading, spacing: 12 * fit) {
            Text("快速切台").font(.system(size: 17 * fit, weight: .semibold)).foregroundStyle(Color.white.opacity(0.65))
            ScrollViewReader { proxy in
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 14 * fit) {
                        ForEach(radio.stations) { s in item(s) }
                    }
                    .padding(.vertical, 6 * fit)
                    .padding(.horizontal, 4 * fit)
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
            RadioLogo(station: s, size: 60 * fit, letter: true)
                .padding(4 * fit)
                .overlay {
                    if on {
                        RoundedRectangle(cornerRadius: 17 * fit, style: .continuous)
                            .stroke(RadioVintage.amber, lineWidth: 3)
                    }
                }
        }
        .buttonStyle(.plain)
        .id(s.id)
        .accessibilityLabel(s.name)
    }
}
