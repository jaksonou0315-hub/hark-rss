import SwiftUI
import AVFoundation
import ImageIO

/// 1.23.76 开机动画：冷启动全屏静音播放 boot.mp4（6 秒），播完或轻点跳过。
/// 不打断其他 App 的音频（ambient + mixWithOthers）；片库在后台照常并行读取。
struct BootVideo: View {
    var done: () -> Void
    @State private var player: AVPlayer?
    @State private var leaving = false
    @State private var endObs: Any?
    /// 1.23.88：前半段的电影海报换成片库里随机的海报（磁盘缓存里挑竖图）；不够 4 张就放原视频
    @State private var reel: [UIImage] = []
    @State private var reelIndex = 0
    @State private var showVideo = true
    @State private var reelFade = 0.45

    var body: some View {
        ZStack {
            Color(red: 0.06, green: 0.06, blue: 0.06).ignoresSafeArea()
            if let player { BootLayer(player: player).ignoresSafeArea().opacity(showVideo ? 1 : 0) }
            if !showVideo, reel.indices.contains(reelIndex) {
                // 1.23.166 改用 UIKit 图层交叉淡入（GPU 合成），不再每帧重建 SwiftUI 全屏图，切换不卡
                ReelLayer(image: reel[reelIndex], index: reelIndex, fade: reelFade)
                    .ignoresSafeArea()
            }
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
        player = p
        showVideo = false
        // 保险：最多 11 秒也进主页
        DispatchQueue.main.asyncAfter(deadline: .now() + 11) { leave() }
        DispatchQueue.global(qos: .userInitiated).async {
            let imgs = Self.libraryPosters(30)
            DispatchQueue.main.async { runReel(imgs, p) }
        }
    }

    /// 1.23.92 用户：去掉最后的 logo，改成约 9 秒的海报动画，先慢后快，直接进主页
    private func runReel(_ imgs: [UIImage], _ p: AVPlayer) {
        guard !leaving else { return }
        guard imgs.count >= 4 else {
            // 海报太少：放原视频，到 logo 出现前（3.3 秒）就进主页
            showVideo = true; p.play()
            endObs = p.addBoundaryTimeObserver(forTimes: [NSValue(time: CMTime(seconds: 3.3, preferredTimescale: 600))], queue: .main) { leave() }
            return
        }
        // 30 帧，间隔 1.2 s × 0.87^i（最短 0.06 s），合计约 9 秒；海报少就循环用
        reel = (0..<30).map { imgs[$0 % imgs.count] }
        reelIndex = 0
        var t = 0.0
        for i in 1..<reel.count {
            let gap = max(0.06, 1.2 * pow(0.87, Double(i - 1)))
            t += gap
            let fade = min(0.45, gap * 0.7)
            DispatchQueue.main.asyncAfter(deadline: .now() + t) {
                guard !leaving else { return }
                reelFade = fade; reelIndex = i
            }
        }
        DispatchQueue.main.asyncAfter(deadline: .now() + t + 0.25) { leave() }
    }
    /// 海报磁盘缓存里随机挑竖图（宽 < 高 × 0.8），缩到 900 px
    static func libraryPosters(_ n: Int) -> [UIImage] {
        let files = ((try? FileManager.default.contentsOfDirectory(at: PosterCache.dir, includingPropertiesForKeys: nil)) ?? []).shuffled()
        var out: [UIImage] = []
        for u in files.prefix(n * 4) {
            guard out.count < n, let src = CGImageSourceCreateWithURL(u as CFURL, nil),
                  let pr = CGImageSourceCopyPropertiesAtIndex(src, 0, nil) as? [CFString: Any],
                  let w = pr[kCGImagePropertyPixelWidth] as? Int, let h = pr[kCGImagePropertyPixelHeight] as? Int,
                  Double(w) < Double(h) * 0.8 else { continue }
            let o: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true, kCGImageSourceCreateThumbnailWithTransform: true, kCGImageSourceThumbnailMaxPixelSize: 800]
            // 1.23.166 后台先解码好，切换时主线程不再解码（之前会卡在某张海报）
            if let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, o as CFDictionary) {
                let img = UIImage(cgImage: cg)
                out.append(img.preparingForDisplay() ?? img)
            }
        }
        return out
    }
    private func leave() {
        guard !leaving else { return }
        withAnimation(.easeInOut(duration: 0.6)) { leaving = true }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.65) {
            if let o = endObs { player?.removeTimeObserver(o); endObs = nil }
            player?.pause(); player = nil; done()
        }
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

/// 1.23.166 开屏海报：两层 UIImageView 交叉淡入 + 由 1.18 缩到 1.08，全部在 Core Animation 上跑
private struct ReelLayer: UIViewRepresentable {
    let image: UIImage
    let index: Int
    let fade: Double
    final class V: UIView {
        let a = UIImageView(), b = UIImageView()
        var shown = -1
        lazy var front: UIImageView = a
        override init(frame: CGRect) {
            super.init(frame: frame)
            clipsToBounds = true; backgroundColor = .clear
            for iv in [a, b] {
                iv.contentMode = .scaleAspectFill; iv.clipsToBounds = true
                iv.frame = bounds; iv.autoresizingMask = [.flexibleWidth, .flexibleHeight]
                iv.transform = CGAffineTransform(scaleX: 1.08, y: 1.08)
                addSubview(iv)
            }
            b.alpha = 0
        }
        required init?(coder: NSCoder) { fatalError() }
        func show(_ img: UIImage, _ i: Int, _ fade: Double) {
            guard i != shown else { return }
            let first = shown < 0
            shown = i
            let old = front, new = (old === a) ? b : a
            if first { old.image = img; return }
            new.layer.removeAllAnimations()
            new.alpha = 0
            new.image = img
            front = new
            new.transform = CGAffineTransform(scaleX: 1.18, y: 1.18)
            bringSubviewToFront(new)
            UIView.animate(withDuration: fade, delay: 0, options: [.curveEaseInOut, .allowUserInteraction, .beginFromCurrentState]) {
                new.alpha = 1
                new.transform = CGAffineTransform(scaleX: 1.08, y: 1.08)
            } completion: { [weak self] _ in
                if self?.front === new { old.alpha = 0 }
            }
        }
    }
    func makeUIView(context: Context) -> V { let v = V(); v.show(image, index, fade); return v }
    func updateUIView(_ v: V, context: Context) { v.show(image, index, fade) }
}
