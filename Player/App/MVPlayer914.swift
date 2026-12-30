import SwiftUI
import UIKit

// MARK: - 914 MV 走音乐播放器（像 Apple Music）
// MV 不再跳影视播放器：进音乐队列，画面显示在音乐播放页海报位（16:9），
// 下方标题/进度/控制不变；右下角不加放大钮，点 MV 画面自动全屏横屏，
// 退出回音乐页，同一引擎不重开、进度不断。引擎 AV 优先，失败 MPV，再失败 VLC。

extension MusicTrack {
    /// 914/973 MV 判定：身份标记优先（编辑改掉 album 不丢身份），旧数据回退 album="MV" 哨兵
    var isMV914: Bool { file.isVideo && (isMV973 == true || album == "MV") }
}

/// 914 MV 画面容器：MusicPlayer 持有唯一一个，内嵌/全屏之间搬家不重建引擎表面。
/// AVPlayerLayer / MPVView / VLC drawable 都挂在这里面，layout 时同步 layer 尺寸。
final class MVContainer914: UIView {
    var onLayout914: (() -> Void)?
    override func layoutSubviews() {
        super.layoutSubviews()
        onLayout914?()
    }
}

/// 把播放器的 MV 容器搬进当前 SwiftUI 位置（海报位/歌词小窗/全屏）。
/// token 变了强制 updateUIView，全屏退出后内嵌位靠它把容器搬回来。
struct MVSurface914: UIViewRepresentable {
    var token: Int = 0
    /// 973 当前曲 id：换曲时 updateUIView 必跑（旧版只靠 token，换 MV 表面不刷新）
    var trackID973: String = ""
    /// 973 加载中遮住表面：上一支末帧不盖新画面，底下黑底/缩略图占位，首帧就绪（loading 落）再露
    var conceal973: Bool = false
    /// 973 本槽是全屏槽：claim 表面所有权，内嵌槽在 claim 期间不抢容器（见 MusicPlayer）
    var fullscreen973: Bool = false
    final class Coordinator973 { var fullscreen973 = false }
    func makeCoordinator() -> Coordinator973 { Coordinator973() }
    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .black
        v.clipsToBounds = true
        return v
    }
    func updateUIView(_ uiView: UIView, context: Context) {
        context.coordinator.fullscreen973 = fullscreen973
        // 973 所有权：全屏 claim 期间内嵌槽直接返回，连 conceal 都不碰
        // （旋转/底层重渲染时海报槽 update 抢容器是全屏黑屏根因）
        if fullscreen973 {
            MusicPlayer.shared.mvFullscreenClaim973 = true
        } else if MusicPlayer.shared.mvFullscreenClaim973 {
            return
        }
        let c = MusicPlayer.shared.mvContainer914
        c.backgroundColor = .black   // 973 容器恒黑底，表面未出帧不透上一支残影
        c.isHidden = conceal973
        guard c.superview !== uiView else { return }
        c.removeFromSuperview()
        c.translatesAutoresizingMaskIntoConstraints = false
        uiView.addSubview(c)
        NSLayoutConstraint.activate([
            c.leadingAnchor.constraint(equalTo: uiView.leadingAnchor),
            c.trailingAnchor.constraint(equalTo: uiView.trailingAnchor),
            c.topAnchor.constraint(equalTo: uiView.topAnchor),
            c.bottomAnchor.constraint(equalTo: uiView.bottomAnchor),
        ])
        // 973 搬家后强制 layout：旋转中 bounds 已变时 AV/MPV 表面 frame 同步跟上，不等下一帧
        c.setNeedsLayout()
        c.layoutIfNeeded()
    }
    /// 973 宿主视图被移除（歌词小窗⇄主槽切换、iPad 旋转换槽、全屏关闭）时把容器摘下：
    /// 原先容器留在已移除视图里，新槽 update 若没跑到就黑屏；摘下后任一新槽 update 必搬入。
    /// 新槽先搬走时 superview 已不是本宿主，不误摘。
    static func dismantleUIView(_ uiView: UIView, coordinator: Coordinator973) {
        // 973 全屏槽拆除即释放所有权，内嵌槽随后靠 onDismiss token 把容器搬回海报位
        if coordinator.fullscreen973 { MusicPlayer.shared.mvFullscreenClaim973 = false }
        let c = MusicPlayer.shared.mvContainer914
        if c.superview === uiView { c.removeFromSuperview() }
    }
}

/// 914 MV 全屏：横屏全屏画面 + 极简控制（关闭/播放暂停/进度），点画面显隐控制。
/// 同一引擎表面搬进来，退出搬回海报位，播放进度不断。切到非 MV（队列下一首是歌）自动退出。
struct MVFullscreen914: View {
    @ObservedObject private var player = MusicPlayer.shared
    var onClose: () -> Void
    @State private var showControls = true
    @State private var scrub: Double?
    @State private var hideTask: Task<Void, Never>?

    var body: some View {
        ZStack {
            Color.black.ignoresSafeArea()
            MVSurface914(token: 1, trackID973: player.current?.id ?? "",
                         conceal973: player.loading,
                         fullscreen973: true)   // 973 全屏 claim 所有权，内嵌槽不抢；换支遮末帧至首帧
                .ignoresSafeArea()
            // 930 透明点按层盖视频表面（UIKit 表面吞 SwiftUI onTapGesture 同 930 槽修复），
            // 点画面显隐控制；控制层在其上，按钮点按不被这层抢。
            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .onTapGesture { withAnimation(.easeOut(duration: 0.2)) { showControls.toggle() }; scheduleHide() }
                .accessibilityHidden(true)
            // 933 全屏黑屏有状态：缓冲转圈写明，失败明说可重试/退出，不再纯黑无提示
            if player.loading || player.buffering973 {
                VStack(spacing: 10) {
                    ProgressView().tint(.white).scaleEffect(1.3)
                    Text(player.loading ? "正在加载…" : "正在缓冲…").font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
                }
                .padding(.horizontal, 24).padding(.vertical, 18)
                .background(RoundedRectangle(cornerRadius: 16).fill(.black.opacity(0.55)))
                .allowsHitTesting(false)
            } else if let err933 = player.error, !player.playing {
                VStack(spacing: 12) {
                    Image(systemName: "exclamationmark.triangle")
                        .font(.system(size: 32)).foregroundStyle(.orange)
                    Text(err933).font(.system(size: 15, weight: .medium))
                        .foregroundStyle(.white).multilineTextAlignment(.center)
                    HStack(spacing: 12) {
                        Button("重试播放") { player.toggle() }
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(.black)
                            .padding(.horizontal, 22).frame(height: 42)
                            .background(Color.white, in: Capsule())
                        Button("退出全屏") { onClose() }
                            .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 22).frame(height: 42)
                            .background(Color.white.opacity(0.18), in: Capsule())
                    }
                }
                .padding(24)
                .background(RoundedRectangle(cornerRadius: 18).fill(.black.opacity(0.6)))
                .padding(.horizontal, 32)
            }
            // 973 全屏 note/boundary 胶囊：toast 在 fullScreenCover 底下看不见，
            // 换引擎/只出声/边界反馈在全屏里靠这颗胶囊（4 秒自清，不挡点按）
            if let note973 = player.mvNote973 ?? player.boundary973 {
                Text(note973)
                    .font(.system(size: 13, weight: .semibold)).foregroundStyle(.white)
                    .lineLimit(2).multilineTextAlignment(.center)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background(Capsule().fill(.black.opacity(0.6)))
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)
                    .padding(.top, 64).padding(.horizontal, 32)
                    .allowsHitTesting(false)
            }
            if showControls {
                VStack(spacing: 0) {
                    HStack {
                        Button { onClose() } label: {
                            Image(systemName: "xmark")
                                .font(.system(size: 20, weight: .semibold))
                                .foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel("退出全屏")
                        Spacer()
                        if let t = player.current {
                            Text("\(t.title) · \(t.artist)")
                                .font(.system(size: 15, weight: .semibold))
                                .foregroundStyle(.white)
                                .lineLimit(1)
                        }
                        Spacer()
                        Color.clear.frame(width: 44, height: 44)
                    }
                    .padding(.horizontal, 12)
                    .background(LinearGradient(colors: [.black.opacity(0.55), .clear],
                                               startPoint: .top, endPoint: .bottom))
                    Spacer()
                    HStack(spacing: 14) {
                        Button { player.toggle() } label: {
                            Image(systemName: player.playing ? "pause.fill" : "play.fill")
                                .font(.system(size: 24))
                                .foregroundStyle(.white)
                                .frame(width: 44, height: 44)
                                .contentShape(Rectangle())
                        }
                        .accessibilityLabel(player.playing ? "暂停" : "播放")
                        MusicClockView { e in
                            // 973 时长未知/错误态不给假量程：Slider 禁用变暗、右端明说时长未知，
                            // 原先 0...1 假量程可拖但 seek 不生效，像假按钮
                            let durKnown973 = player.duration > 0 && player.error == nil
                            HStack(spacing: 10) {
                                Text(MusicTime.text(scrub ?? e))
                                    .font(.system(size: 13).monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.85))
                                Slider(value: Binding(
                                    get: { min(scrub ?? e, max(player.duration, 0)) },
                                    set: { scrub = $0 }),
                                       in: 0...max(player.duration, 1)) { editing in
                                    if !editing, let s = scrub {
                                        if durKnown973 { player.seek(s) }
                                        scrub = nil
                                    }
                                    scheduleHide()
                                }
                                .tint(.white)
                                .disabled(!durKnown973)
                                .opacity(durKnown973 ? 1 : 0.35)
                                .accessibilityLabel(durKnown973 ? "播放进度" : "时长未知，进度不可拖动")
                                Text(durKnown973
                                     ? "-" + MusicTime.text(max(player.duration - (scrub ?? e), 0))
                                     : "时长未知")
                                    .font(.system(size: 13).monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.85))
                            }
                        }
                    }
                    .padding(.horizontal, 20)
                    .padding(.bottom, 10)
                    .background(LinearGradient(colors: [.clear, .black.opacity(0.55)],
                                               startPoint: .top, endPoint: .bottom))
                }
                .transition(.opacity)
            }
        }
        .preferredColorScheme(.dark)
        .dynamicTypeSize(.large)   // 字号锁定
        .onAppear {
            // 974 点画面全屏强制横屏（共用入口：跟握持边+呈现动画吞请求重试）
            OrientationLock.enterFullscreen974()
            scheduleHide()
        }
        .onDisappear {
            hideTask?.cancel()
            // 974 退出恢复竖屏；正常关闭先走 leavePlayer，这里兜底自动退出等路径
            OrientationLock.exitFullscreen974()
        }
        .onChange(of: player.current?.id) { _, _ in
            scrub = nil   // 973 换支清拖动态，不拿上一支位置 seek 新支
            if player.current?.isMV914 != true { onClose() }   // 队列切到歌：退回音乐页
        }
        // 973 暂停/错误/加载中控制层不自动隐藏（原先暂停后 3.5 秒藏掉，播放键找不着）；
        // 恢复播放再起 3.5 秒计时
        .onChange(of: player.playing) { _, playing973 in
            if playing973 {
                scheduleHide()
            } else {
                hideTask?.cancel()
                withAnimation(.easeOut(duration: 0.2)) { showControls = true }
            }
        }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        // 973 只在真播放且无错误/加载时才自动隐藏
        guard showControls, player.playing, player.error == nil, !player.loading else { return }
        hideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard !Task.isCancelled, scrub == nil, player.playing else { return }
            withAnimation(.easeOut(duration: 0.25)) { showControls = false }
        }
    }
}
