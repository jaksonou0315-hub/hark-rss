import SwiftUI
import AVFoundation
import MediaPlayer

// MARK: - 电台播放页宿主（852 按用户 RadioNowPlayingView 整换呈现，功能全保留）
// 旧奶油玻璃泡/FM 刻度卡/收藏分享胶囊布局删除（RadioPlayerCard.swift 已清空）；
// 播放走 RadioPlay/MusicPlayer 原链路，收藏 RadioStore，睡眠 RadioSleepSheet，
// ⋯ 底部弹窗 RadioPlayerSheet556，分享系统面板，列表选台，音量读写系统音量，
// 线路耗时复用 839 StreamProbe 实测当前台地址。字号锁定在新页内挂。

struct RadioPlayerView: View {
    @ObservedObject private var radio = RadioStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var probe852 = StreamProbe.shared
    @Environment(\.dismiss) private var dismiss
    @State private var showSleep = false
    @State private var showMenu556 = false   // 1.23.556 播放页 ⋯ 改底部弹窗
    @State private var showList852 = false
    @State private var share852: ShareItem852?
    @State private var volume852 = Double(AVAudioSession.sharedInstance().outputVolume)
    @State private var volumeSetAt852 = Date.distantPast
    @State private var artId852: UUID?
    @State private var artImg852: UIImage?

    /// 正在放的台；没放就显示首页电台 / 第一个
    private var station: RadioStation? { RadioAccent.station }

    var body: some View {
        ZStack {
            if let s = station {
                page852(s)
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
        .sheet(isPresented: $showList852) { stationList852 }
        .sheet(item: $share852) { item in
            ActivityShare852(items: [item.url])
                .presentationDetents([.medium, .large])
        }
        .radioToastHost()
        .environment(\.colorScheme, .dark)
        .dynamicTypeSize(.large)
        .onAppear {
            RadioListenClock.shared.start()
            volume852 = Double(AVAudioSession.sharedInstance().outputVolume)
        }
        .onReceive(NotificationCenter.default.publisher(
            for: Notification.Name("AVSystemController_SystemVolumeDidChangeNotification"))) { _ in
            syncVolume852()
        }
        .onReceive(Timer.publish(every: 0.5, on: .main, in: .common).autoconnect()) { _ in
            syncVolume852()
        }
        .background(RadioVolumeHost852().frame(width: 1, height: 1).opacity(0.01))
    }

    // MARK: 新播放页（真实数据喂入）

    private func page852(_ s: RadioStation) -> some View {
        let live: Bool = radio.station(for: player.current)?.id == s.id
        return RadioNowPlayingView(
            stationName: s.name,
            nowPlaying: nowLine852(s, live: live),
            detail: detail852(s),
            artwork: artwork852(s),
            listenedText: { RadioListenClock.text(RadioListenClock.shared.elapsed($0)) },
            lineLabel: lineLabel852(s),
            level: nil,
            isLive: live,
            isLoading: live && player.loading,
            isPlaying: Binding(
                get: { live && player.playing },
                set: { want in
                    if want {
                        if live { player.resume() } else { RadioToast.shared.showIf(RadioPlay.play(s)) }
                    } else if live && player.playing {
                        player.pause()
                    }
                }),
            isFavorite: Binding(
                get: { radio.isFav(s.id) },
                set: { _ in
                    let fav: Bool = radio.isFav(s.id)
                    radio.toggleFav(s.id)
                    RadioToast.shared.show(fav ? "已取消收藏" : "已收藏 \(s.name)")
                }),
            volume: Binding(
                get: { volume852 },
                set: { v in
                    volume852 = v
                    volumeSetAt852 = Date()
                    RadioVolume852.apply(v)
                }),
            onPrev: { RadioToast.shared.showIf(RadioPlay.step(-1, from: s)) },
            onNext: { RadioToast.shared.showIf(RadioPlay.step(1, from: s)) },
            onShare: {
                if let u = URL(string: s.url), u.scheme != nil {
                    share852 = ShareItem852(url: u)
                } else {
                    RadioToast.shared.show("这个台的地址无效，无法分享")
                }
            },
            onSleepTimer: { showSleep = true },
            onStationList: { showList852 = true },
            onMore: {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { showMenu556 = true }
            },
            onDismissDrag852: { dismiss() }
        )
        .task(id: s.id) {
            if let u = URL(string: s.url) { probe852.request(u) }
            artId852 = s.id
            artImg852 = nil
            if let logo = s.logo, !logo.isEmpty {
                let img = await ArtworkManager.shared.image(logo, .hero)
                if artId852 == s.id { artImg852 = img }
            }
        }
    }

    private func nowLine852(_ s: RadioStation, live: Bool) -> String {
        if live, let t = player.radioNowTitle, !t.isEmpty { return "正在播放 · " + t }
        return (live ? "正在播放 · " : "待播放 · ") + RadioCategory.of(s)
    }

    private func detail852(_ s: RadioStation) -> String {
        if let v = RadioFreq.value(s.name) {
            return "FM " + RadioFreq.text(v) + " MHz · " + RadioCategory.of(s)
        }
        return RadioStore.formatLabel(s) + " · " + RadioCategory.of(s)
    }

    private func artwork852(_ s: RadioStation) -> Image {
        if artId852 == s.id, let img = artImg852 { return Image(uiImage: img) }
        if let ui = BgImages467.radio { return Image(uiImage: ui) }
        return Image(systemName: "radio")
    }

    private func lineLabel852(_ s: RadioStation) -> String? {
        guard let u = URL(string: s.url), let h = probe852.health(u) else { return nil }
        return "线路 1 · " + h.label
    }

    /// 睡眠定时剩余（弹窗行右值；没开为空）
    private var sleepValue556: String {
        guard let end = player.sleepAt else { return "" }
        return "剩 " + RadioListenClock.text(max(end.timeIntervalSinceNow, 0))
    }

    private func closeMenu556() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { showMenu556 = false }
    }

    // MARK: 选台列表（底行 list.bullet）

    private var stationList852: some View {
        NavigationStack {
            List(radio.stations) { s in
                let live: Bool = radio.station(for: player.current)?.id == s.id
                Button {
                    showList852 = false
                    RadioToast.shared.showIf(RadioPlay.tap(s))
                } label: {
                    HStack(spacing: 12) {
                        RadioLogo(station: s, size: 44, corner671: 10)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.name)
                                .font(.system(size: 16, weight: live ? .bold : .regular))
                                .foregroundStyle(live ? RadioStyle.gold : Color.white)
                                .lineLimit(1)
                            Text(RadioCategory.of(s))
                                .font(.system(size: 13))
                                .foregroundStyle(Color.white.opacity(0.55))
                                .lineLimit(1)
                        }
                        Spacer()
                        if live {
                            Image(systemName: player.playing ? "speaker.wave.2.fill" : "pause.fill")
                                .font(.system(size: 14, weight: .semibold))
                                .foregroundStyle(RadioStyle.gold)
                        }
                    }
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .listRowBackground(Color.white.opacity(0.06))
            }
            .scrollContentBackground(.hidden)
            .background(Color(red: 0.08, green: 0.05, blue: 0.03).ignoresSafeArea())
            .navigationTitle("电台列表")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { showList852 = false }
                }
            }
        }
        .environment(\.colorScheme, .dark)
        .dynamicTypeSize(.large)
        .presentationDetents([.medium, .large])
        .presentationDragIndicator(.visible)
    }

    // MARK: 系统音量同步（硬件键 / 控制中心改了跟上；拖动后 1 秒内不拉回）

    private func syncVolume852() {
        guard Date().timeIntervalSince(volumeSetAt852) > 1 else { return }
        let v = Double(AVAudioSession.sharedInstance().outputVolume)
        if abs(v - volume852) > 0.01 { volume852 = v }
    }
}

/// 852 系统音量写入：借 MPVolumeView 内部 UISlider（同 M3VolumeBar 已验证口径，
/// 宿主给真实尺寸并强制 layout、递归找 slider；找不到时静默，轮询同步会把条拉回真值）
enum RadioVolume852 {
    static let host = MPVolumeView(frame: CGRect(x: -2000, y: -2000, width: 160, height: 40))

    static func apply(_ v: Double) {
        host.showsRouteButton = false
        host.layoutIfNeeded()
        func find(_ view: UIView) -> UISlider? {
            if let sl = view as? UISlider { return sl }
            for sub in view.subviews { if let r = find(sub) { return r } }
            return nil
        }
        find(host)?.setValue(Float(min(max(v, 0), 1)), animated: false)
    }
}

private struct RadioVolumeHost852: UIViewRepresentable {
    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        RadioVolume852.host.showsRouteButton = false
        v.addSubview(RadioVolume852.host)
        RadioVolume852.host.layoutIfNeeded()
        return v
    }
    func updateUIView(_ v: UIView, context: Context) {
        if RadioVolume852.host.superview !== v { v.addSubview(RadioVolume852.host) }
        RadioVolume852.host.layoutIfNeeded()
    }
}

private struct ShareItem852: Identifiable {
    let url: URL
    var id: String { url.absoluteString }
}

private struct ActivityShare852: UIViewControllerRepresentable {
    let items: [Any]
    func makeUIViewController(context: Context) -> UIActivityViewController {
        UIActivityViewController(activityItems: items, applicationActivities: nil)
    }
    func updateUIViewController(_ vc: UIActivityViewController, context: Context) {}
}
