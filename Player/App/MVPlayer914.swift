import SwiftUI
import UIKit

// MARK: - 914 MV 走音乐播放器（像 Apple Music）
// MV 不再跳影视播放器：进音乐队列，画面显示在音乐播放页海报位（16:9），
// 下方标题/进度/控制不变；右下角不加放大钮，点 MV 画面自动全屏横屏，
// 退出回音乐页，同一引擎不重开、进度不断。引擎 AV 优先，失败 MPV，再失败 VLC。

extension MusicTrack {
    /// 914 MV 判定：扫描进 MV 库的视频文件（parseMV 标 album="MV"）
    var isMV914: Bool { album == "MV" && file.isVideo }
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
    func makeUIView(context: Context) -> UIView {
        let v = UIView()
        v.backgroundColor = .black
        v.clipsToBounds = true
        return v
    }
    func updateUIView(_ uiView: UIView, context: Context) {
        let c = MusicPlayer.shared.mvContainer914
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
            MVSurface914(token: 1)
                .ignoresSafeArea()
            // 930 透明点按层盖视频表面（UIKit 表面吞 SwiftUI onTapGesture 同 930 槽修复），
            // 点画面显隐控制；控制层在其上，按钮点按不被这层抢。
            Color.clear
                .contentShape(Rectangle())
                .ignoresSafeArea()
                .onTapGesture { withAnimation(.easeOut(duration: 0.2)) { showControls.toggle() }; scheduleHide() }
                .accessibilityHidden(true)
            // 933 全屏黑屏有状态：缓冲转圈写明，失败明说可重试/退出，不再纯黑无提示
            if player.loading {
                VStack(spacing: 10) {
                    ProgressView().tint(.white).scaleEffect(1.3)
                    Text("正在缓冲…").font(.system(size: 14, weight: .medium)).foregroundStyle(.white)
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
                            HStack(spacing: 10) {
                                Text(MusicTime.text(scrub ?? e))
                                    .font(.system(size: 13).monospacedDigit())
                                    .foregroundStyle(.white.opacity(0.85))
                                Slider(value: Binding(
                                    get: { scrub ?? e },
                                    set: { scrub = $0 }),
                                       in: 0...max(player.duration, 1)) { editing in
                                    if !editing, let s = scrub { player.seek(s); scrub = nil }
                                    scheduleHide()
                                }
                                .tint(.white)
                                Text("-" + MusicTime.text(max(player.duration - (scrub ?? e), 0)))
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
            OrientationLock.set(.landscape, force: .landscapeRight)   // iPad 内部 no-op，跟随设备
            scheduleHide()
        }
        .onDisappear {
            hideTask?.cancel()
            OrientationLock.set(.portrait, force: .portrait)
        }
        .onChange(of: player.current?.id) { _, _ in
            if player.current?.isMV914 != true { onClose() }   // 队列切到歌：退回音乐页
        }
    }

    private func scheduleHide() {
        hideTask?.cancel()
        guard showControls else { return }
        hideTask = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 3_500_000_000)
            guard !Task.isCancelled, scrub == nil else { return }
            withAnimation(.easeOut(duration: 0.25)) { showControls = false }
        }
    }
}
