import SwiftUI
import AVFoundation

/// 1.23.76 开机动画：冷启动全屏静音播放 boot.mp4（6 秒），播完或轻点跳过。
/// 不打断其他 App 的音频（ambient + mixWithOthers）；片库在后台照常并行读取。
struct BootVideo: View {
    var done: () -> Void
    @State private var player: AVPlayer?
    @State private var leaving = false

    var body: some View {
        ZStack {
            Color(red: 0.06, green: 0.06, blue: 0.06).ignoresSafeArea()
            if let player { BootLayer(player: player).ignoresSafeArea() }
        }
        .opacity(leaving ? 0 : 1)
        .contentShape(Rectangle())
        .onTapGesture { leave() }
        .onAppear(perform: start)
    }

    private func start() {
        guard player == nil, let url = Bundle.main.url(forResource: "boot", withExtension: "mp4") else { done(); return }
        try? AVAudioSession.sharedInstance().setCategory(.ambient, options: [.mixWithOthers])
        let p = AVPlayer(url: url)
        p.isMuted = true
        p.preventsDisplaySleepDuringVideoPlayback = false
        NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: p.currentItem, queue: .main) { _ in leave() }
        player = p
        p.play()
        // 保险：视频出问题时最多 7 秒也进主页
        DispatchQueue.main.asyncAfter(deadline: .now() + 7) { leave() }
    }
    private func leave() {
        guard !leaving else { return }
        withAnimation(.easeOut(duration: 0.35)) { leaving = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { player?.pause(); player = nil; done() }
    }
}

/// aspect-fill：横屏/iPad 裁边居中，不拉伸
private struct BootLayer: UIViewRepresentable {
    let player: AVPlayer
    final class V: UIView {
        override class var layerClass: AnyClass { AVPlayerLayer.self }
        var pl: AVPlayerLayer { layer as! AVPlayerLayer }
    }
    func makeUIView(context: Context) -> V {
        let v = V(); v.backgroundColor = .clear
        v.pl.player = player; v.pl.videoGravity = .resizeAspectFill
        return v
    }
    func updateUIView(_ v: V, context: Context) { v.pl.player = player }
}
