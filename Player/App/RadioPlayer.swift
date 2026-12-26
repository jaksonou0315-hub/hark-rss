import SwiftUI

// MARK: - 电台播放页宿主（860 按用户 RadioNowPlayingView 完整版整换 852，功能真接）
// 调台范围 = 收藏列表（无收藏用当前台单台、表盘旋钮照显不可拖；当前台不在
// 收藏时置于列表首位，保证页面显示正在放的台、旋钮可转进收藏）。频率
// RadioFreq 从台名解析，读不出 nil 表盘按列表位置落点不造假（878）。
// 播放走 RadioPlay/MusicPlayer 原链路，
// 收藏 RadioStore，睡眠 RadioSleepSheet，⋯ 底部弹窗 RadioPlayerSheet556，
// 分享系统面板（shareURL851 校验），已收听 RadioListenClock 真实累计。
// 旧 852 元素按新版删除：电平柱、音量细轨（含系统音量写入/同步）、
// 选台列表钮与列表页、线路耗时测速、节目/详情行。字号锁定在新页内挂。

struct RadioPlayerView: View {
    @ObservedObject private var radio = RadioStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @Environment(\.dismiss) private var dismiss
    @State private var showSleep = false
    @State private var menuStation860: RadioStation?   // ⋯ 弹窗作用台（可为预览台）
    @State private var share860: ShareItem860?
    @State private var tuneIndex860 = 0
    @State private var art860: [UUID: UIImage] = [:]

    /// 正在放的台；没放就显示首页电台 / 第一个
    private var station: RadioStation? { RadioAccent.station }

    /// 调台列表：收藏（按收藏先后）；无收藏 = 当前台单台；
    /// 当前台不在收藏时置首位（收藏计数含它，回报已明说）
    private var tuning860: [RadioStation] {
        let favs: [RadioStation] = radio.favs.compactMap { id in
            radio.stations.first { $0.id == id }
        }
        guard let s = station else { return favs }
        if favs.isEmpty { return [s] }
        if favs.contains(where: { $0.id == s.id }) { return favs }
        return [s] + favs
    }

    var body: some View {
        ZStack {
            if let s = station {
                page860(s)
                if let m = menuStation860 {
                    RadioPlayerSheet556(station: m, fav: radio.isFav(m.id),
                                        sleepValue: sleepValue556,
                                        onSleep: {
                                            menuStation860 = nil
                                            DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                                                showSleep = true
                                            }
                                        },
                                        onFav: {
                                            let fav: Bool = radio.isFav(m.id)
                                            radio.toggleFav(m.id)
                                            RadioToast.shared.show(fav ? "已取消收藏" : "已收藏 \(m.name)")
                                            menuStation860 = nil
                                        },
                                        onClose: { menuStation860 = nil })
                }
            } else {
                // 661 空状态出口：返回钮（fullScreenCover 无系统关闭是死路）
                VStack(spacing: 14) {
                    Image(systemName: "radio").font(.system(size: 40)).foregroundStyle(Color.white.opacity(0.65))
                    Text("还没有电台").foregroundStyle(Color.white.opacity(0.65))
                    Button("返回") { dismiss() }.glassButton(prominent: true)
                }
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .background(Color(red: 0.08, green: 0.05, blue: 0.03).ignoresSafeArea())
            }
        }
        .sheet(isPresented: $showSleep) { RadioSleepSheet() }
        .sheet(item: $share860) { item in
            ActivityShare860(items: [item.url])
                .presentationDetents([.medium, .large])
        }
        .radioToastHost()
        .environment(\.colorScheme, .dark)
        .dynamicTypeSize(.large)
        .onAppear { RadioListenClock.shared.start() }
        .onDisappear { art860 = [:] }   // 875 台标预载离页释放，不常驻全量
        .task(id: station?.id) { syncIndex860() }
        .onChange(of: radio.favs) { _, _ in syncIndex860() }
        .task(id: "\(tuning860.map(\.id))|\(tuneIndex860)") { await loadArt860() }
    }

    // MARK: 新播放页（真实数据喂入）

    private func page860(_ s: RadioStation) -> some View {
        let live: Bool = radio.station(for: player.current)?.id == s.id
        let list: [RadioStation] = tuning860
        return RadioNowPlayingView(
            stations: list.map(playerStation860),
            currentIndex: $tuneIndex860,
            listLabel860: radio.favs.isEmpty ? "电台" : "收藏",
            listenedText860: { RadioListenClock.text(RadioListenClock.shared.elapsed($0)) },
            isPlaying: Binding(
                get: { live && player.playing },
                set: { want in
                    if want {
                        if live { player.resume() } else { RadioToast.shared.showIf(RadioPlay.play(s)) }
                    } else if live && player.playing {
                        player.pause()
                    }
                }),
            isLoading860: live && player.loading,
            isFavorite860: { ps in
                guard let id = UUID(uuidString: ps.id) else { return false }
                return radio.isFav(id)
            },
            onToggleFavorite860: { ps in
                guard let st = station860(ps) else { return }
                let fav: Bool = radio.isFav(st.id)
                radio.toggleFav(st.id)
                RadioToast.shared.show(fav ? "已取消收藏" : "已收藏 \(st.name)")
            },
            onTune: { ps in
                guard let st = station860(ps) else { return }
                if st.id == s.id {
                    if !live { RadioToast.shared.showIf(RadioPlay.play(st)) }
                    return
                }
                if let msg = RadioPlay.play(st) {
                    RadioToast.shared.show(msg)
                    syncIndex860()   // 切台被拦（如仅 Wi-Fi）：旋钮/页面回当前台
                }
            },
            onSleepTimer: { showSleep = true },
            onShare: { ps in
                guard let st = station860(ps) else { return }
                if let u = st.shareURL851 {
                    share860 = ShareItem860(url: u)
                } else {
                    RadioToast.shared.show("这个台的地址无效，无法分享")
                }
            },
            onMore: { ps in
                guard let st = station860(ps) else { return }
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    menuStation860 = st
                }
            },
            onDismissDrag860: { dismiss() }
        )
    }

    private func playerStation860(_ s: RadioStation) -> RadioPlayerStation {
        RadioPlayerStation(
            id: s.id.uuidString,
            name: s.name,
            frequencyMHz: RadioFreq.value(s.name),
            region: s.group ?? RadioCategory.of(s),
            artwork: art860[s.id].map { Image(uiImage: $0) },
            accent860: RadioArt.color(s),
            initial860: RadioArt.initial(s.name)
        )
    }

    private func station860(_ ps: RadioPlayerStation) -> RadioStation? {
        guard let id = UUID(uuidString: ps.id) else { return nil }
        return radio.stations.first { $0.id == id }
    }

    /// 当前台在调台列表中的位置（换台/收藏变化后同步旋钮与页面）
    private func syncIndex860() {
        guard let s = station,
              let i = tuning860.firstIndex(where: { $0.id == s.id }) else { return }
        if tuneIndex860 != i { tuneIndex860 = i }
    }

    /// 调台台标懒载 + 875 释放：只载当前台 ±2（旧全量预载收藏台标常驻内存），
    /// 列表外旧图剔除；远处预览台暂显渐变+首字，切到附近自动补载。
    private func loadArt860() async {
        let list = tuning860
        guard !list.isEmpty else { art860 = [:]; return }
        let alive = Set(list.map(\.id))
        art860 = art860.filter { alive.contains($0.key) }
        let center = min(max(tuneIndex860, 0), max(list.count - 1, 0))
        for i in max(0, center - 2)...min(list.count - 1, center + 2) where list.indices.contains(i) {
            let s = list[i]
            guard art860[s.id] == nil, let logo = s.logo, !logo.isEmpty else { continue }
            if let img = await ArtworkManager.shared.image(logo, .hero) {
                if !Task.isCancelled { art860[s.id] = img }
            }
        }
    }

    /// 睡眠定时剩余（弹窗行右值；没开为空）
    private var sleepValue556: String {
        guard let end = player.sleepAt else { return "" }
        return "剩 " + RadioListenClock.text(max(end.timeIntervalSinceNow, 0))
    }
}

private struct ShareItem860: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

private struct ActivityShare860: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
