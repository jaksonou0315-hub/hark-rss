import AVKit
import UIKit

/// 画中画 for VLC/MPV: copy the video view's frames into an AVSampleBufferDisplayLayer and hand that to
/// AVPictureInPictureController (sample-buffer content source, iOS 15+).
final class SamplePiP: NSObject, AVPictureInPictureSampleBufferPlaybackDelegate, AVPictureInPictureControllerDelegate {
    let layer = AVSampleBufferDisplayLayer()
    private var pip: AVPictureInPictureController?
    private weak var source: UIView?
    private var feedTimer: DispatchSourceTimer?
    private var pool: CVPixelBufferPool?
    private var poolSize = CGSize.zero
    private let poolLock = NSLock()
    var isPlaying: () -> Bool = { false }
    var setPlaying: (Bool) -> Void = { _ in }
    var skipBy: (Double) -> Void = { _ in }
    var duration: () -> Double = { 0 }
    var current: () -> Double = { 0 }
    var onState: (Bool) -> Void = { _ in }
    /// 875 H18 小窗静帧通知：后台拿不到引擎帧（VLC/MPV VO 停转）时 true，
    /// 上层明说静帧不假装有画面；恢复喂帧 false
    var onFrozen875: (Bool) -> Void = { _ in }
    /// 879 引擎直喂 layer（MPV vo_avfoundation）：我方停喂帧/停静帧判定，只留状态快照与 invalidate
    var externalFeed879 = false
    /// 879 PiP 即将开始（按钮/自动都走 willStart）：上层在此切引擎 VO
    var onWillStart879: () -> Void = {}
    // 875 H17 播放状态快照：isPlaying/duration/current 闭包捕获主 actor 的
    // PlayerController，旧实现在 grabQ/系统回调队列直接调用 = 跨 actor 竞态崩溃。
    // 改主线程喂帧时刷新快照，系统回调只读快照（锁保护）。
    private let stateLock875 = NSLock()
    private var snapPlaying875 = false
    private var snapDuration875 = 0.0
    private var snapCurrent875 = 0.0
    private var generation875 = 0          // detach/重 attach 世代，旧 tick 作废
    private var frozen875 = false
    private var lastFrameAt875 = Date()
    private var lastPushAt875 = Date.distantPast
    private var lastSnapAt875 = Date.distantPast   // grabQ 独占
    private func bumpGeneration875() -> Int {
        stateLock875.lock(); defer { stateLock875.unlock() }
        generation875 += 1
        return generation875
    }
    private func generationOK875(_ g: Int) -> Bool {
        stateLock875.lock(); defer { stateLock875.unlock() }
        return g == generation875
    }
    private func setFrozen875(_ f: Bool) {
        stateLock875.lock()
        let changed = frozen875 != f
        frozen875 = f
        stateLock875.unlock()
        if changed { DispatchQueue.main.async { [weak self] in self?.onFrozen875(f) } }
    }
    /// The engine's own decoded frame (MPV). The view copy freezes in the background because Metal stops drawing there.
    var frameSource: () -> CGImage? = { nil }
    /// 873 真实视频尺寸（MPV video-params / VLC videoSize）：小窗比例按它走，不按全屏宿主 bounds
    var videoSize: () -> CGSize = { .zero }
    private let grabQ = DispatchQueue(label: "pip.grab", qos: .userInitiated)
    private var activeStorage875 = false
    private(set) var active: Bool {   // 875 H17 grabQ 读/主线程写，锁保护
        get { stateLock875.lock(); defer { stateLock875.unlock() }; return activeStorage875 }
        set { stateLock875.lock(); activeStorage875 = newValue; stateLock875.unlock() }
    }
    /// 873 当前画面宽高比 w/h（帧尺寸优先，其次 videoSize）；layer frame 按它 aspect-fit 进宿主，
    /// 系统据 layer bounds 定小窗比例——旧实现 frame=宿主全屏 bounds，4:3 老剧小窗被撑成宽屏大黑边
    private var aspect873: CGFloat = 0
    private var renderSize873 = CGSize.zero
    private var lastInvalidate873 = Date.distantPast

    static var supported: Bool { AVPictureInPictureController.isPictureInPictureSupported() }

    @MainActor func attach(to view: UIView, auto: Bool) {
        _ = bumpGeneration875()
        source = view
        layer.videoGravity = .resizeAspect
        let host = view.superview ?? view
        // 875 layer 换宿主：旋转/全屏换 VideoSurface 后旧宿主已不在屏，
        // layer 还挂旧处小窗黑。宿主变了就迁移。
        if layer.superlayer !== host.layer {
            layer.removeFromSuperlayer()
            host.layer.insertSublayer(layer, at: 0)
        }
        layoutLayer873()
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback)
        try? AVAudioSession.sharedInstance().setActive(true)
        if pip == nil {
            let src = AVPictureInPictureController.ContentSource(sampleBufferDisplayLayer: layer, playbackDelegate: self)
            let p = AVPictureInPictureController(contentSource: src)
            p.delegate = self
            p.canStartPictureInPictureAutomaticallyFromInline = auto
            pip = p
        }
        startFeeding(fps: 4)   // a slow trickle keeps the layer ready for auto-PiP
    }

    /// 851 返回 false = 没 attach（设置关画中画/原生内核未 setup），上层明说不静默
    @MainActor @discardableResult func toggle() -> Bool {
        guard let p = pip else { return false }
        if p.isPictureInPictureActive { p.stopPictureInPicture(); return true }
        layoutLayer873()
        startFeeding(fps: 24)
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.25) { p.startPictureInPicture() }
        return true
    }

    @MainActor func detach() {
        _ = bumpGeneration875()   // 875 H17 在飞 tick/push 全部作废，不再 enqueue 到已拆 layer
        feedTimer?.cancel(); feedTimer = nil
        pip?.stopPictureInPicture(); pip = nil
        active = false
        setFrozen875(false)
        layer.flushAndRemoveImage(); layer.removeFromSuperlayer()
    }

    /// 873 layer frame 按视频真实比例 aspect-fit 居中进宿主 bounds（宿主旋转/尺寸变时跟随）
    @MainActor private func layoutLayer873() {
        guard let host = layer.superlayer else { return }
        let b = host.bounds
        guard b.width > 1, b.height > 1 else { return }
        let vs = videoSize()
        stateLock875.lock()
        if vs.width > 1, vs.height > 1 { aspect873 = vs.width / vs.height }
        let a = aspect873 > 0 ? aspect873 : b.width / b.height
        stateLock875.unlock()
        var w = b.width, h = w / a
        if h > b.height { h = b.height; w = h * a }
        let f = CGRect(x: (b.width - w) / 2, y: (b.height - h) / 2, width: w, height: h)
        if layer.frame != f { layer.frame = f }
    }

    /// 873 喂帧定时器改 DispatchSourceTimer 跑在 grabQ：旧 RunLoop.main Timer 进后台被系统挂起，
    /// 回桌面后不再喂帧、小窗纯黑（后台 audio 模式在，app 没被杀，只是主 runloop 定时器不走）。
    /// 抓帧/缩放/enqueue 全在 grabQ 串行做，只有 view 拷贝与 layer 布局回主线程。
    private func startFeeding(fps: Double) {
        feedTimer?.cancel()
        let gen875 = bumpGeneration875()
        let t = DispatchSource.makeTimerSource(queue: grabQ)
        t.schedule(deadline: .now(), repeating: 1 / fps, leeway: .milliseconds(4))
        t.setEventHandler { [weak self] in
            guard let self, self.generationOK875(gen875) else { return }
            self.feedTick873(gen875)
        }
        t.resume()
        feedTimer = t
    }

    /// grabQ 上跑（875 H17：主 actor 闭包只在主线程快照刷新时调用，
    /// 本函数只调引擎帧源——Player 侧已改为直接捕获 engine 不经 controller）
    private func feedTick873(_ gen875: Int) {
        // 快照刷新（主线程，节流 0.5 秒）：isPlaying/duration/current 在此读
        if Date().timeIntervalSince(lastSnapAt875) > 0.5 {
            lastSnapAt875 = Date()
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generationOK875(gen875) else { return }
                let playing = self.isPlaying()
                let dur = self.duration()
                let cur = self.current()
                self.stateLock875.lock()
                self.snapPlaying875 = playing
                self.snapDuration875 = dur
                self.snapCurrent875 = cur
                self.stateLock875.unlock()
            }
        }
        if active {
            // 873 系统只在 invalidatePlaybackState 后重查 timeRange/isPaused；旧实现从不 invalidate，
            // 启动瞬间 duration=0/未播放的快照被系统缓存成「直播+满格进度+播放钮」一直不变。每秒刷新一次。
            if Date().timeIntervalSince(lastInvalidate873) > 1 {
                lastInvalidate873 = Date()
                DispatchQueue.main.async { [weak self] in self?.pip?.invalidatePlaybackState() }
            }
            if externalFeed879 { return }   // 879 引擎直喂，不抢 layer、不报静帧
            if let img = frameSource() {
                lastFrameAt875 = Date()
                setFrozen875(false)
                pushImage(img, gen875)
                return
            }
            // 873 引擎帧拿不到（VLC 无 pipFrame / MPV 后台 VO 停转）：前台才退回 view 拷贝；
            // 后台 drawHierarchy 只能画出黑图，喂进去会把小窗最后一帧盖成纯黑——宁可停喂保最后一帧
            // 875 H18 停喂超过 2 秒明说静帧（上层占位文案），不假装有画面
            if Date().timeIntervalSince(lastFrameAt875) > 2 {
                DispatchQueue.main.async { [weak self] in
                    guard let self else { return }
                    if UIApplication.shared.applicationState != .active {
                        self.setFrozen875(true)
                    }
                }
            }
            DispatchQueue.main.async { [weak self] in
                guard let self, self.generationOK875(gen875),
                      UIApplication.shared.applicationState == .active else { return }
                self.lastFrameAt875 = Date()
                self.setFrozen875(false)
                self.layoutLayer873(); self.pushView(gen875)
            }
            return
        }
        DispatchQueue.main.async { [weak self] in
            guard let self, self.generationOK875(gen875) else { return }
            self.layoutLayer873(); self.pushView(gen875)
        }
    }

    /// grabQ 上跑：引擎解码帧缩放后 enqueue；比例以帧真实尺寸为准
    private func pushImage(_ img: CGImage, _ gen875: Int) {
        guard img.width > 1, img.height > 1, generationOK875(gen875) else { return }
        // 875 MPV 4K 帧拷贝成本：源帧 >1920 宽时喂帧节流到约 12fps，
        // 缩放绘制是主成本，小窗 24fps 无收益
        if img.width > 1920 {
            if Date().timeIntervalSince(lastPushAt875) < 1.0 / 12 { return }
            lastPushAt875 = Date()
        }
        let a = CGFloat(img.width) / CGFloat(img.height)
        stateLock875.lock()
        let aspectChanged875 = abs(a - aspect873) > 0.01
        if aspectChanged875 { aspect873 = a }
        let renderW875 = renderSize873.width
        stateLock875.unlock()
        if aspectChanged875 {
            DispatchQueue.main.async { [weak self] in self?.layoutLayer873() }
        }
        // 873 按系统给的 renderSize 缩放（封顶 960 宽），小窗多大喂多大，不无谓搬 4K
        let targetW = renderW875 > 1 ? min(960, max(320, renderW875 * 2)) : 960
        let w = min(Int(targetW), img.width)
        let sz = CGSize(width: w & ~1, height: (w * img.height / img.width) & ~1)
        guard sz.width > 1, sz.height > 1, let pb = makeBuffer(sz) else { return }
        CVPixelBufferLockBaseAddress(pb, [])
        if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: Int(sz.width), height: Int(sz.height), bitsPerComponent: 8,
                               bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            ctx.interpolationQuality = .medium
            ctx.draw(img, in: CGRect(origin: .zero, size: sz))
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
        if generationOK875(gen875) { enqueue(pb) }   // 875 detach 后不喂已拆 layer
    }

    private func makeBuffer(_ sz: CGSize) -> CVPixelBuffer? {
        poolLock.lock(); defer { poolLock.unlock() }
        if pool == nil || poolSize != sz {
            poolSize = sz
            let attrs: [String: Any] = [kCVPixelBufferPixelFormatTypeKey as String: kCVPixelFormatType_32BGRA,
                                        kCVPixelBufferWidthKey as String: Int(sz.width), kCVPixelBufferHeightKey as String: Int(sz.height),
                                        kCVPixelBufferIOSurfacePropertiesKey as String: [:], kCVPixelBufferCGImageCompatibilityKey as String: true,
                                        kCVPixelBufferCGBitmapContextCompatibilityKey as String: true]
            pool = nil
            CVPixelBufferPoolCreate(nil, nil, attrs as CFDictionary, &pool)
        }
        guard let pool else { return nil }
        var pb: CVPixelBuffer?
        CVPixelBufferPoolCreatePixelBuffer(nil, pool, &pb)
        return pb
    }

    /// 主线程：拷贝视频 view。873 只裁视频真实比例的居中区域——旧实现整屏拷贝把上下/左右黑边
    /// 烘进帧里，小窗比例与黑边双错；裁后帧比例=视频比例，与 layer frame 一致
    @MainActor private func pushView(_ gen875: Int) {
        guard generationOK875(gen875), let v = source, v.bounds.width > 1, v.bounds.height > 1 else { return }
        let vs = videoSize()
        stateLock875.lock(); let aspect875 = aspect873; stateLock875.unlock()
        let va: CGFloat = (vs.width > 1 && vs.height > 1) ? vs.width / vs.height
            : (aspect875 > 0 ? aspect875 : v.bounds.width / v.bounds.height)
        var src = v.bounds
        if v.bounds.width / v.bounds.height > va {
            src.size.width = v.bounds.height * va
            src.origin.x = (v.bounds.width - src.width) / 2
        } else {
            src.size.height = v.bounds.width / va
            src.origin.y = (v.bounds.height - src.height) / 2
        }
        let w = min(960, src.width * 2)
        let sz = CGSize(width: Int(w) & ~1, height: Int(w / va) & ~1)
        guard sz.width > 1, sz.height > 1, let pb = makeBuffer(sz) else { return }
        CVPixelBufferLockBaseAddress(pb, [])
        if let ctx = CGContext(data: CVPixelBufferGetBaseAddress(pb), width: Int(sz.width), height: Int(sz.height), bitsPerComponent: 8,
                               bytesPerRow: CVPixelBufferGetBytesPerRow(pb), space: CGColorSpaceCreateDeviceRGB(),
                               bitmapInfo: CGImageAlphaInfo.premultipliedFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue) {
            ctx.setFillColor(UIColor.black.cgColor); ctx.fill(CGRect(origin: .zero, size: sz))
            ctx.translateBy(x: 0, y: sz.height)
            ctx.scaleBy(x: sz.width / src.width, y: -sz.height / src.height)
            UIGraphicsPushContext(ctx)
            v.drawHierarchy(in: CGRect(x: -src.minX, y: -src.minY, width: v.bounds.width, height: v.bounds.height),
                            afterScreenUpdates: false)
            UIGraphicsPopContext()
        }
        CVPixelBufferUnlockBaseAddress(pb, [])
        if generationOK875(gen875) { enqueue(pb) }
    }

    private func enqueue(_ pb: CVPixelBuffer) {
        var fmt: CMVideoFormatDescription?
        CMVideoFormatDescriptionCreateForImageBuffer(allocator: nil, imageBuffer: pb, formatDescriptionOut: &fmt)
        guard let fmt else { return }
        var timing = CMSampleTimingInfo(duration: .invalid, presentationTimeStamp: CMClockGetTime(CMClockGetHostTimeClock()), decodeTimeStamp: .invalid)
        var sb: CMSampleBuffer?
        CMSampleBufferCreateReadyWithImageBuffer(allocator: nil, imageBuffer: pb, formatDescription: fmt, sampleTiming: &timing, sampleBufferOut: &sb)
        guard let sb else { return }
        if let arr = CMSampleBufferGetSampleAttachmentsArray(sb, createIfNecessary: true), CFArrayGetCount(arr) > 0 {
            let d = unsafeBitCast(CFArrayGetValueAtIndex(arr, 0), to: CFMutableDictionary.self)
            CFDictionarySetValue(d, Unmanaged.passUnretained(kCMSampleAttachmentKey_DisplayImmediately).toOpaque(), Unmanaged.passUnretained(kCFBooleanTrue).toOpaque())
        }
        // 873 后台回来/解码器要求 flush 时先 flush 再喂，否则 layer 停在黑帧不再显示新帧
        if layer.status == .failed || layer.requiresFlushToResumeDecoding { layer.flush() }
        layer.enqueue(sb)
    }

    // MARK: AVPictureInPictureSampleBufferPlaybackDelegate
    func pictureInPictureController(_ c: AVPictureInPictureController, setPlaying playing: Bool) {
        DispatchQueue.main.async {
            self.setPlaying(playing)
            self.pip?.invalidatePlaybackState()
        }
    }
    func pictureInPictureControllerTimeRangeForPlayback(_ c: AVPictureInPictureController) -> CMTimeRange {
        // 875 H17 系统回调队列只读主线程刷新的快照，不直调主 actor 闭包
        stateLock875.lock()
        let d = snapDuration875, now = snapCurrent875
        stateLock875.unlock()
        // 873 点播报真实时长/进度；duration 还没读到时才报 live 占位，873 每秒 invalidate 后自动纠正
        guard d > 0 else { return CMTimeRange(start: .negativeInfinity, duration: .positiveInfinity) }
        let start = CACurrentMediaTime() - min(max(now, 0), d)
        return CMTimeRange(start: CMTime(seconds: start, preferredTimescale: 600), duration: CMTime(seconds: d, preferredTimescale: 600))
    }
    func pictureInPictureControllerIsPlaybackPaused(_ c: AVPictureInPictureController) -> Bool {
        stateLock875.lock(); defer { stateLock875.unlock() }
        return !snapPlaying875
    }
    func pictureInPictureController(_ c: AVPictureInPictureController, didTransitionToRenderSize newRenderSize: CMVideoDimensions) {
        stateLock875.lock()
        renderSize873 = CGSize(width: CGFloat(newRenderSize.width), height: CGFloat(newRenderSize.height))
        stateLock875.unlock()
    }
    func pictureInPictureController(_ c: AVPictureInPictureController, skipByInterval skipInterval: CMTime, completion: @escaping () -> Void) {
        DispatchQueue.main.async {
            self.skipBy(skipInterval.seconds)
            self.pip?.invalidatePlaybackState()
            completion()
        }
    }

    // MARK: AVPictureInPictureControllerDelegate
    func pictureInPictureControllerWillStartPictureInPicture(_ c: AVPictureInPictureController) {
        DispatchQueue.main.async {
            self.onWillStart879()   // 879 先切引擎 VO 直喂，再开喂帧状态机
            self.active = true
            self.lastFrameAt875 = Date()
            self.layoutLayer873()
            self.startFeeding(fps: 24)
            self.onState(true)
            self.pip?.invalidatePlaybackState()
        }
    }
    /// 873 点小窗回全屏：播放页一直挂着（引擎没停、喂帧源就是它），直接报恢复成功；
    /// 旧实现没实现此回调，系统不知道界面已恢复
    func pictureInPictureController(_ c: AVPictureInPictureController,
                                    restoreUserInterfaceForPictureInPictureStopWithCompletionHandler completionHandler: @escaping (Bool) -> Void) {
        // 875 restore 真判定：源 view 还在窗口里才报恢复成功；
        // 播放页已拆（source 无 window）报 false，系统不假装已恢复
        DispatchQueue.main.async { [weak self] in
            completionHandler(self?.source?.window != nil)
        }
    }
    func pictureInPictureControllerDidStopPictureInPicture(_ c: AVPictureInPictureController) {
        DispatchQueue.main.async {
            self.active = false
            self.setFrozen875(false)
            self.startFeeding(fps: 4)
            self.onState(false)
        }
    }
    func pictureInPictureController(_ c: AVPictureInPictureController, failedToStartPictureInPictureWithError error: Error) {
        DispatchQueue.main.async {
            self.active = false
            self.startFeeding(fps: 4)
            self.onState(false)
        }
    }
}
