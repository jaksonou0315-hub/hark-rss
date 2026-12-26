import Foundation
import UIKit
import VLCKitSPM
import Libmpv

/// What PlayerController needs from a playback backend (VLC or mpv).
enum EngineState { case opening, buffering, playing, paused, ended, error }

@MainActor
protocol MediaEngine: AnyObject {
    /// 1.23.39：播放时读到的真实媒体信息（MPV track-list / video-params），写回详情页的媒体信息
    func mediaInfo() -> MediaInfo?
    var view: UIView { get }
    var name: String { get }
    func open(_ p: PlayableMedia)
    func play()
    func pause()
    var isPlaying: Bool { get }
    var state: EngineState { get }
    var timeMs: Int32 { get }
    var lengthMs: Int32 { get }
    var position: Float { get }
    func seek(position: Float)
    func seek(ms: Int32)
    func jump(seconds: Int32)
    var subtitleTracks: [TrackInfo] { get }
    var audioTracks: [TrackInfo] { get }
    var currentSub: Int32 { get }
    var currentAudio: Int32 { get }
    func selectSub(_ id: Int32)
    func selectAudio(_ id: Int32)
    func setRate(_ r: Float)
    func setSubDelay(ms: Int)
    func addSubtitle(_ url: URL, select: Bool)
    func applySubtitleStyle()
    /// "Dolby TrueHD" / "Dolby Digital Plus" / …, nil when not Dolby/DTS
    var audioBadge: String? { get }
    /// true when the stream itself reports Dolby Vision (mpv only)
    var reportsDolbyVision: Bool { get }
    func stop()
    /// 副字幕 from an embedded text track; false when the engine can't (VLC).
    func selectSecondarySub(_ id: Int32) -> Bool
    /// Moves subtitles vertically (0 top … 100 bottom); false when the engine can't (VLC / AVPlayer).
    func setSubPosition(_ p: Double) -> Bool
}
extension MediaEngine {
    func selectSecondarySub(_ id: Int32) -> Bool { false }
    func setSubPosition(_ p: Double) -> Bool { false }
    /// The current decoded video frame for 画中画, or nil (then the view is copied). Called off the main thread.
    func pipFrame() -> CGImage? { nil }
    func mediaInfo() -> MediaInfo? { nil }
}

enum EngineKind: String, CaseIterable { case auto, mpv, vlc
    var label: String {
        switch self { case .auto: return "自动"; case .mpv: return "MPV"; case .vlc: return "VLC" }
    }
}

/// Synchronous on-disk log of the last mpv session (survives a hard crash).
enum MPVLog {
    static let dir = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    static let file = dir.appendingPathComponent("mpv-hark.log")
    static let mpvFile = dir.appendingPathComponent("mpv-core.log")
    private static let lock = NSLock()
    static func reset() {
        lock.lock(); defer { lock.unlock() }
        try? Data().write(to: file); try? FileManager.default.removeItem(at: mpvFile)
    }
    static func write(_ line: String) {
        lock.lock(); defer { lock.unlock() }
        guard let h = try? FileHandle(forWritingTo: file) else {
            try? (line + "\n").data(using: .utf8)?.write(to: file); return
        }
        h.seekToEndOfFile(); h.write((line + "\n").data(using: .utf8)!); try? h.synchronize(); try? h.close()
    }
    static func combined() -> String {
        let a = (try? String(contentsOf: file, encoding: .utf8)) ?? ""
        let b = (try? String(contentsOf: mpvFile, encoding: .utf8)) ?? ""
        return a + "\n===== mpv log-file =====\n" + b
    }
}

/// Breadcrumb so a hard crash inside libmpv is noticed on next launch; auto mode then falls back to VLC.
enum MPVGuard {
    private static let d = UserDefaults.standard
    static func mark(_ step: String) { d.set(step, forKey: "mpv.step"); d.synchronize() }
    static func clear() { d.removeObject(forKey: "mpv.step") }
    /// Call once at launch.
    static func checkLastRun() {
        if let s = d.string(forKey: "mpv.step") {
            d.set(s, forKey: "mpv.crashStep"); d.set(true, forKey: "mpv.crashed"); clear()
        }
    }
    static var crashed: Bool { d.bool(forKey: "mpv.crashed") }
    static var crashStep: String? { d.string(forKey: "mpv.crashStep") }
    static func reset() { d.removeObject(forKey: "mpv.crashed"); d.removeObject(forKey: "mpv.crashStep") }
}

extension EngineChooser {
    /// mpv (libplacebo) maps Dolby Vision / HDR correctly; VLC stays for SMB streams (mpv build has no smb) and as fallback.
    static func useMPV(_ r: PlayRequest, local: Bool) -> Bool {
        if r.source.kind == .smb && !local { return false }
        // VLC cannot send a Cookie header, and 115's CDN refuses links without one: always mpv for 115 streams
        if r.source.kind == .pan115 && !local { return true }
        switch AppSettings.shared.mkvEngine {
        case .vlc: return false
        case .mpv: return true
        case .auto:
            if MPVGuard.crashed { return false }
            let n = r.file.name.lowercased()
            return DolbyBadges.nameHintsDV(r.file.name) || n.contains("hdr") || n.contains("2160p") || n.contains("4k")
                || n.contains("uhd") || n.contains("hevc") || n.contains("x265") || n.contains("h265") || n.contains("h.265")
                || DolbyBadges.nameHintsAtmos(r.file.name) || n.contains("truehd")
        }
    }
}

// MARK: - VLC

@MainActor
final class VLCEngine: MediaEngine {
    let player: VLCMediaPlayer = {
        var o = SubtitleStyle.shared.vlcOptions
        if AppSettings.shared.dolbyStereo { o.append("--stereo-mode=1") }
        return VLCMediaPlayer(options: o)
    }()
    let view = UIView()
    var name: String { "VLC" }

    init() {
        view.backgroundColor = .black
        player.drawable = view
    }

    func open(_ p: PlayableMedia) {
        let media = VLCMedia(url: p.url)
        for o in p.vlcOptions { media.addOption(o) }
        player.media = media
        player.play()
    }
    func play() { player.play() }
    func pause() { player.pause() }
    var isPlaying: Bool { player.isPlaying }
    var state: EngineState {
        switch player.state {
        case .opening: return .opening
        case .buffering: return player.isPlaying ? .playing : .buffering
        case .ended: return .ended
        case .error: return .error
        case .paused: return .paused
        case .stopped:
            let t = timeMs, l = lengthMs
            return (t > 0 && l > 0 && l - t < 3000) ? .ended : .paused
        default: return player.isPlaying ? .playing : .paused
        }
    }
    var timeMs: Int32 { player.time.intValue }
    var lengthMs: Int32 { player.media?.length.intValue ?? 0 }
    var position: Float { player.position }
    func seek(position: Float) { player.position = position }
    func seek(ms: Int32) { player.time = VLCTime(int: ms) }
    func jump(seconds s: Int32) { if s > 0 { player.jumpForward(s) } else { player.jumpBackward(-s) } }
    var subtitleTracks: [TrackInfo] {
        let sn = (player.videoSubTitlesNames as? [String]) ?? []
        let si = (player.videoSubTitlesIndexes as? [NSNumber]) ?? []
        return zip(si, sn).map { TrackInfo(id: $0.int32Value, name: $1) }
    }
    var audioTracks: [TrackInfo] {
        let an = (player.audioTrackNames as? [String]) ?? []
        let ai = (player.audioTrackIndexes as? [NSNumber]) ?? []
        return zip(ai, an).map { TrackInfo(id: $0.int32Value, name: $1) }
    }
    var currentSub: Int32 { player.currentVideoSubTitleIndex }
    var currentAudio: Int32 { player.currentAudioTrackIndex }
    func selectSub(_ id: Int32) { player.currentVideoSubTitleIndex = id }
    func selectAudio(_ id: Int32) { player.currentAudioTrackIndex = id }
    func setRate(_ r: Float) { player.rate = r }
    func setSubDelay(ms: Int) { player.currentVideoSubTitleDelay = ms * 1000 }
    func addSubtitle(_ url: URL, select: Bool) { player.addPlaybackSlave(url, type: .subtitle, enforce: select) }

    func applySubtitleStyle() {
        let st = SubtitleStyle.shared
        let p = player as NSObject
        func call(_ name: String, _ v: Any) {
            let sel = NSSelectorFromString(name)
            if p.responds(to: sel) { p.perform(sel, with: v) }
        }
        call("setTextRendererFont:", st.vlcFontName as NSString)
        call("setTextRendererFontSize:", NSNumber(value: st.vlcRelFontSize))
        call("setTextRendererFontColor:", NSNumber(value: st.color))
        call("setTextRendererFontForceBold:", NSNumber(value: st.bold))
        let cur = player.currentVideoSubTitleIndex
        if cur >= 0 {
            player.currentVideoSubTitleIndex = -1
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.15) { [weak self] in self?.player.currentVideoSubTitleIndex = cur }
        }
    }

    var audioBadge: String? {
        let infos = (player.media?.tracksInformation as? [[String: Any]]) ?? []
        var audio: String?
        for t in infos where (t[VLCMediaTracksInformationType] as? String) == VLCMediaTracksInformationTypeAudio {
            if let c = (t[VLCMediaTracksInformationCodec] as? NSNumber)?.uint32Value, let a = DolbyBadges.audioBadge(fourcc: c) {
                if audio == nil || a == "Dolby TrueHD" { audio = a }
            }
        }
        return audio
    }
    var reportsDolbyVision: Bool { false }
    func stop() { player.stop() }
}

// MARK: - mpv (libplacebo: Dolby Vision profile 5/8 reshaping, HDR tone mapping, EDR output)

final class MPVMetalLayer: CAMetalLayer {
    // MoltenVK may set 1x1 to force-complete presentation (mpv#13651)
    override var drawableSize: CGSize {
        get { super.drawableSize }
        set { if Int(newValue.width) > 1 && Int(newValue.height) > 1 { super.drawableSize = newValue } }
    }
    // EDR has to be switched on the main thread
    override var wantsExtendedDynamicRangeContent: Bool {
        get { super.wantsExtendedDynamicRangeContent }
        set {
            if Thread.isMainThread { super.wantsExtendedDynamicRangeContent = newValue }
            else { DispatchQueue.main.async { super.wantsExtendedDynamicRangeContent = newValue } }
        }
    }
}

final class MPVView: UIView {
    override class var layerClass: AnyClass { MPVMetalLayer.self }
    var metalLayer: MPVMetalLayer { layer as! MPVMetalLayer }
    /// mpv's MoltenVK context only re-reads the layer size on a VO reconfig, so rotation needs a nudge.
    var onResize: (() -> Void)?
    private var lastSize: CGSize = .zero
    private var resizeWork: DispatchWorkItem?
    override func layoutSubviews() {
        super.layoutSubviews()
        if bounds.width > 1, bounds.height > 1, bounds.size != lastSize {
            let had = lastSize != .zero
            lastSize = bounds.size
            if had {
                resizeWork?.cancel()
                let w = DispatchWorkItem { [weak self] in self?.onResize?() }
                resizeWork = w
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.25, execute: w)
            }
        }
        let sc = window?.screen.nativeScale ?? UIScreen.main.nativeScale
        metalLayer.contentsScale = sc
        let sz = CGSize(width: bounds.width * sc, height: bounds.height * sc)
        if sz.width > 1, sz.height > 1, metalLayer.drawableSize != sz { metalLayer.drawableSize = sz }
    }
}

/// Owns the mpv handle; events are drained on a private queue.
final class MPVCore: @unchecked Sendable {
    private(set) var handle: OpaquePointer?
    private let q = DispatchQueue(label: "mpv.events", qos: .userInitiated)
    private let lock = NSLock()
    private var _ended = false, _error: String?, _loaded = false, _net: String?
    /// last HTTP / network failure mpv logged (ffmpeg's 「HTTP error 403 Forbidden」 etc.), shown with the error
    var lastNetError: String? { lock.lock(); defer { lock.unlock() }; return _net }
    var ended: Bool { lock.lock(); defer { lock.unlock() }; return _ended }
    var error: String? { lock.lock(); defer { lock.unlock() }; return _error }
    var loaded: Bool { lock.lock(); defer { lock.unlock() }; return _loaded }

    init(layer: CAMetalLayer) {
        MPVGuard.mark("create")
        guard let m = mpv_create() else { MPVGuard.clear(); return }
        handle = m
        var l = layer
        mpv_set_option(m, "wid", MPV_FORMAT_INT64, &l)
        let s = AppSettings.shared
        let hdrScreen = UIScreen.main.potentialEDRHeadroom > 1.0
        var opts: [(String, String)] = [
            ("vo", "gpu-next"), ("gpu-api", "vulkan"), ("gpu-context", "moltenvk"),
            ("hwdec", "videotoolbox"), ("video-rotate", "no"),
            ("target-colorspace-hint", hdrScreen ? "yes" : "no"),
            ("tone-mapping", "auto"), ("hdr-compute-peak", "auto"),
            ("keep-open", "yes"), ("idle", "yes"), ("input-default-bindings", "no"),
            ("cache", "yes"), ("demuxer-max-bytes", "200MiB"), ("demuxer-max-back-bytes", "50MiB"),
            ("demuxer-readahead-secs", "20"), ("network-timeout", "30"),
            ("audio-channels", s.dolbyStereo ? "stereo" : "auto-safe"),
            ("subs-fallback", "yes"), ("sub-auto", "no"), ("osd-level", "0"),
            ("ytdl", "no"), ("load-scripts", "no"),
        ]
        if !s.subtitleEncoding.isEmpty { opts.append(("sub-codepage", s.subtitleEncoding)) }
        opts.append(("sub-fonts-dir", SubtitleStyle.fontsDir.path))
        MPVLog.reset()
        MPVLog.write("iOS \(UIDevice.current.systemVersion), EDR headroom \(UIScreen.main.potentialEDRHeadroom)")
        for (k, v) in opts {
            let r = mpv_set_option_string(m, k, v)
            MPVLog.write("opt \(k)=\(v) -> \(r)")
        }
        mpv_set_option_string(m, "log-file", MPVLog.mpvFile.path)
        mpv_set_option_string(m, "msg-level", "all=debug")
        mpv_request_log_messages(m, "debug")
        mpv_set_wakeup_callback(m, { ctx in
            guard let ctx else { return }
            Unmanaged<MPVCore>.fromOpaque(ctx).takeUnretainedValue().drain()
        }, Unmanaged.passUnretained(self).toOpaque())
        MPVGuard.mark("initialize")
        MPVLog.write("mpv_initialize…")
        let r = mpv_initialize(m)
        MPVLog.write("mpv_initialize -> \(r)")
        MPVGuard.mark("ready")
    }

    /// 音乐用：没有画面，只出声；播放列表预取下一首，做到无缝衔接。
    init(audioOnly: Bool) {
        MPVGuard.mark("create")
        guard let m = mpv_create() else { MPVGuard.clear(); return }
        handle = m
        let opts: [(String, String)] = [
            ("vo", "null"), ("vid", "no"), ("audio-display", "no"),
            ("gapless-audio", "yes"), ("prefetch-playlist", "yes"),
            ("keep-open", "no"), ("idle", "yes"), ("input-default-bindings", "no"),
            ("cache", "yes"), ("demuxer-max-bytes", "64MiB"), ("demuxer-max-back-bytes", "16MiB"),
            ("network-timeout", "30"), ("audio-channels", "auto-safe"),
            ("ytdl", "no"), ("load-scripts", "no"), ("osd-level", "0"),
        ]
        for (k, v) in opts { mpv_set_option_string(m, k, v) }
        mpv_request_log_messages(m, "warn")
        mpv_set_wakeup_callback(m, { ctx in
            guard let ctx else { return }
            Unmanaged<MPVCore>.fromOpaque(ctx).takeUnretainedValue().drain()
        }, Unmanaged.passUnretained(self).toOpaque())
        MPVGuard.mark("initialize")
        mpv_initialize(m)
        MPVGuard.clear()
    }

    /// 换下一个文件前清掉上一首留下的「已加载 / 已结束 / 出错」
    func resetState() {
        lock.lock(); _ended = false; _loaded = false; _error = nil; _net = nil; lock.unlock()
    }

    private func drain() {
        q.async { [weak self] in
            guard let self, let m = self.handle else { return }
            while true {
                guard self.handle != nil, let ev = mpv_wait_event(m, 0) else { break }
                let id = ev.pointee.event_id
                if id == MPV_EVENT_NONE { break }
                switch id {
                case MPV_EVENT_LOG_MESSAGE:
                    if let lm = ev.pointee.data?.assumingMemoryBound(to: mpv_event_log_message.self).pointee {
                        let pre = lm.prefix.map { String(cString: $0) } ?? ""
                        let lv = lm.level.map { String(cString: $0) } ?? ""
                        let tx = lm.text.map { String(cString: $0) } ?? ""
                        let t = tx.trimmingCharacters(in: .whitespacesAndNewlines)
                        MPVLog.write("[\(pre)] \(lv): \(t)")
                        if lv == "error" || lv == "warn" || lv == "fatal" {
                            let l = t.lowercased()
                            if l.contains("http error") || l.contains("server returned") || l.contains("forbidden") || l.contains("failed to open")
                                || l.contains("connection") || l.contains("timed out") || l.contains("tls") || l.contains("ssl") {
                                self.lock.lock(); self._net = String(t.prefix(120)); self.lock.unlock()
                            }
                        }
                    }
                case MPV_EVENT_FILE_LOADED:
                    MPVGuard.mark("loaded")
                    self.lock.lock(); self._loaded = true; self._ended = false; self._error = nil; self.lock.unlock()
                case MPV_EVENT_END_FILE:
                    if let d = ev.pointee.data?.assumingMemoryBound(to: mpv_event_end_file.self).pointee {
                        self.lock.lock()
                        if d.reason == MPV_END_FILE_REASON_EOF { self._ended = true }
                        if d.reason == MPV_END_FILE_REASON_ERROR {
                            self._error = "无法播放此文件（" + String(cString: mpv_error_string(d.error)) + (self._net.map { "：" + $0 } ?? "") + "）"
                        }
                        self.lock.unlock()
                    }
                case MPV_EVENT_SHUTDOWN:
                    return
                default: break
                }
            }
        }
    }

    func set(_ k: String, _ v: String) { if let h = handle { mpv_set_property_string(h, k, v) } }
    /// 879 运行时换 wid（vo 切换时指向新 layer）；旧 mpv 不认运行时 wid 时由上层 current-vo 校验兜底回退
    func setWid879(_ layer: CALayer) {
        guard let h = handle else { return }
        var l = Int64(Int(bitPattern: Unmanaged.passUnretained(layer).toOpaque()))
        mpv_set_property(h, "wid", MPV_FORMAT_INT64, &l)
    }
    var currentVO879: String? { getString("current-vo") }
    func getString(_ k: String) -> String? {
        guard let h = handle, let c = mpv_get_property_string(h, k) else { return nil }
        defer { mpv_free(c) }
        return String(cString: c)
    }
    /// Forces a VO reconfig (new layer size) by nudging the aspect override imperceptibly, then clearing it.
    func refitVideo() {
        guard handle != nil, let a = getString("video-params/aspect").flatMap(Double.init), a > 0 else { return }
        set("video-aspect-override", String(format: "%.6f", a * 1.0007))
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.12) { [weak self] in self?.set("video-aspect-override", "-1") }
    }
    func string(_ k: String) -> String? {
        guard let h = handle, let c = mpv_get_property_string(h, k) else { return nil }
        defer { mpv_free(c) }
        return String(cString: c)
    }
    func double(_ k: String) -> Double? {
        guard let h = handle else { return nil }
        var d = 0.0
        return mpv_get_property(h, k, MPV_FORMAT_DOUBLE, &d) >= 0 ? d : nil
    }
    func int(_ k: String) -> Int64? {
        guard let h = handle else { return nil }
        var d: Int64 = 0
        return mpv_get_property(h, k, MPV_FORMAT_INT64, &d) >= 0 ? d : nil
    }
    func flag(_ k: String) -> Bool {
        guard let h = handle else { return false }
        var d: Int32 = 0
        mpv_get_property(h, k, MPV_FORMAT_FLAG, &d)
        return d != 0
    }
    func setFlag(_ k: String, _ v: Bool) {
        guard let h = handle else { return }
        var d: Int32 = v ? 1 : 0
        mpv_set_property(h, k, MPV_FORMAT_FLAG, &d)
    }
    func command(_ args: [String]) {
        guard let h = handle else { return }
        var cargs: [UnsafePointer<CChar>?] = args.map { UnsafePointer(strdup($0)) }
        cargs.append(nil)
        defer { for p in cargs where p != nil { free(UnsafeMutablePointer(mutating: p)) } }
        mpv_command(h, &cargs)
    }
    /// mpv 「screenshot-raw video bgra」: the decoded frame without subtitles, independent of the Metal view
    /// (which stops drawing once the app is in the background). Thread-safe per the libmpv API.
    func rawFrame() -> CGImage? {
        guard let h = handle else { return nil }
        let words: [String] = ["screenshot-raw", "video", "bgra"]
        var cargs: [UnsafePointer<CChar>?] = words.map { UnsafePointer(strdup($0)) }
        cargs.append(nil)
        defer { for p in cargs where p != nil { free(UnsafeMutablePointer(mutating: p)) } }
        var res = mpv_node()
        guard mpv_command_ret(h, &cargs, &res) >= 0 else { return nil }
        defer { mpv_free_node_contents(&res) }
        guard res.format == MPV_FORMAT_NODE_MAP, let list = res.u.list?.pointee else { return nil }
        var w = 0, hgt = 0, stride = 0
        var bytes: UnsafeMutableRawPointer?, size = 0
        for i in 0..<Int(list.num) {
            guard let kp = list.keys?[i] else { continue }
            let k = String(cString: kp), v = list.values[i]
            switch k {
            case "w": w = Int(v.u.int64)
            case "h": hgt = Int(v.u.int64)
            case "stride": stride = Int(v.u.int64)
            case "data": if v.format == MPV_FORMAT_BYTE_ARRAY, let ba = v.u.ba?.pointee { bytes = ba.data; size = ba.size }
            default: break
            }
        }
        guard w > 0, hgt > 0, stride >= w * 4, let bytes, size >= stride * hgt else { return nil }
        let data = Data(bytes: bytes, count: stride * hgt)   // copy: the node is freed on return
        guard let dp = CGDataProvider(data: data as CFData) else { return nil }
        return CGImage(width: w, height: hgt, bitsPerComponent: 8, bitsPerPixel: 32, bytesPerRow: stride,
                       space: CGColorSpaceCreateDeviceRGB(),
                       bitmapInfo: CGBitmapInfo(rawValue: CGImageAlphaInfo.noneSkipFirst.rawValue | CGBitmapInfo.byteOrder32Little.rawValue),
                       provider: dp, decode: nil, shouldInterpolate: true, intent: .defaultIntent)
    }
    func commandAsync(_ args: [String]) {
        guard let h = handle else { return }
        var cargs: [UnsafePointer<CChar>?] = args.map { UnsafePointer(strdup($0)) }
        cargs.append(nil)
        defer { for p in cargs where p != nil { free(UnsafeMutablePointer(mutating: p)) } }
        mpv_command_async(h, 0, &cargs)
    }

    func destroy() {
        guard let h = handle else { return }
        handle = nil
        mpv_set_wakeup_callback(h, nil, nil)
        MPVGuard.mark("terminate")
        // same serial queue as drain(), so mpv_wait_event never runs on a destroyed handle
        q.async { mpv_terminate_destroy(h); DispatchQueue.main.async { MPVGuard.clear() } }
    }
}

@MainActor
final class MPVEngine: MediaEngine {
    private let mview = MPVView()
    var view: UIView { mview }
    var name: String { "MPV" }
    private let core: MPVCore
    func pipFrame() -> CGImage? { core.rawFrame() }
    private var opened = false
    /// 879 PiP 期间 VO 已切 avfoundation（直喂小窗 AVSampleBufferDisplayLayer）
    private(set) var pipVO879 = false

    /// 879 根因：gpu-next/MoltenVK 后台 GPU 被 iOS 停，VO flip 堵死、screenshot-raw 取不到新帧，
    /// 小窗只能停喂保最后一帧（真机证实静帧有声）。MPVKit 自带 vo_avfoundation 直喂
    /// AVSampleBufferDisplayLayer、后台照常出帧。进 PiP 切它、出 PiP 切回 gpu-next（DV/HDR
    /// libplacebo 只在全屏需要）。composite-osd=yes 字幕烧进小窗帧（与旧拷贝帧一致）且走
    /// HDR metadata 路径。切换后上层延时校验 current-vo，不成自动回退旧静帧明说路径。
    func switchToPiPVO879(layer: CALayer) {
        guard !pipVO879 else { return }
        pipVO879 = true
        MPVLog.write("879 pip vo -> avfoundation")
        core.set("vo", "null")
        core.setWid879(layer)
        core.set("vo", "avfoundation")
        core.set("avfoundation-composite-osd", "yes")
    }
    func restoreMainVO879() {
        guard pipVO879 else { return }
        pipVO879 = false
        MPVLog.write("879 pip vo -> gpu-next, current-vo=\(core.currentVO879 ?? "nil")")
        core.set("vo", "null")
        core.setWid879(mview.metalLayer)
        core.set("vo", "gpu-next")
    }
    var voIsAvfoundation879: Bool { core.currentVO879 == "avfoundation" }

    init() {
        mview.backgroundColor = .black
        mview.metalLayer.framebufferOnly = true
        mview.metalLayer.backgroundColor = UIColor.black.cgColor
        mview.metalLayer.contentsScale = UIScreen.main.nativeScale
        core = MPVCore(layer: mview.metalLayer)
        mview.onResize = { [weak core] in core?.refitVideo() }
        applySubtitleStyle()
    }

    func screenshot(to path: String) { core.commandAsync(["screenshot-to-file", path, "video"]) }
    func setFill(_ mode: Int) {
        core.set("keepaspect", mode == 2 ? "no" : "yes")
        core.set("panscan", mode == 1 ? "1.0" : "0.0")
    }
    var videoDims: CGSize {
        CGSize(width: Double(core.int("video-params/w") ?? 0), height: Double(core.int("video-params/h") ?? 0))
    }

    func open(_ p: PlayableMedia) {
        var hdrs: [String] = []
        for (k, v) in p.headers {
            if k.caseInsensitiveCompare("User-Agent") == .orderedSame { core.set("user-agent", v) }
            else if k.caseInsensitiveCompare("Referer") == .orderedSame { core.set("referrer", v) }
            else { hdrs.append("\(k): \(v)") }
        }
        core.command(["change-list", "http-header-fields", "clr", ""])   // 1.23.199 断流重开时不叠加重复的请求头
        for h in hdrs { core.command(["change-list", "http-header-fields", "append", h]) }
        MPVGuard.mark("loadfile")
        core.command(["loadfile", p.url.isFileURL ? p.url.path : p.url.absoluteString, "replace"])
        core.setFlag("pause", false)
        opened = true
    }
    func play() { core.setFlag("pause", false) }
    func pause() { core.setFlag("pause", true) }
    var isPlaying: Bool { core.loaded && !core.flag("pause") && !core.flag("paused-for-cache") && !core.ended }
    var state: EngineState {
        if core.error != nil { return .error }
        if core.ended || core.flag("eof-reached") { return .ended }
        if !core.loaded { return .opening }
        if core.flag("paused-for-cache") || (core.flag("seeking") && core.flag("core-idle")) { return .buffering }
        return core.flag("pause") ? .paused : .playing
    }
    var errorText: String? { core.error }
    var lastNetError: String? { core.lastNetError }
    var timeMs: Int32 { Int32(((core.double("time-pos") ?? 0) * 1000).rounded()) }
    var lengthMs: Int32 { Int32(((core.double("duration") ?? 0) * 1000).rounded()) }
    var position: Float { Float((core.double("percent-pos") ?? 0) / 100) }
    func seek(position p: Float) { core.commandAsync(["seek", String(format: "%.3f", Double(p) * 100), "absolute-percent"]) }
    func seek(ms: Int32) { core.commandAsync(["seek", String(format: "%.3f", Double(ms) / 1000), "absolute"]) }
    func jump(seconds s: Int32) { core.commandAsync(["seek", String(s), "relative"]) }

    private struct T { var type: String; var id: Int32; var name: String; var codec: String; var dv: Bool }
    private func tracks() -> [T] {
        let n = Int(core.int("track-list/count") ?? 0)
        var out: [T] = []
        for i in 0..<n {
            let b = "track-list/\(i)/"
            guard let type = core.string(b + "type"), let id = core.int(b + "id") else { continue }
            var title = core.string(b + "title") ?? ""
            // sub-add'ed files have no title: show the file name (temp copies keep the original name)
            if title.isEmpty, core.flag(b + "external"), let fn = core.string(b + "external-filename") {
                title = ((fn as NSString).lastPathComponent as NSString).deletingPathExtension
            }
            let lang = core.string(b + "lang") ?? ""
            let codec = core.string(b + "codec") ?? ""
            var parts: [String] = []
            if !title.isEmpty { parts.append(title) }
            if !lang.isEmpty { parts.append(lang) }
            if type == "audio" {
                if let ch = core.int(b + "demux-channel-count") { parts.append("\(ch)ch") }
                if !codec.isEmpty { parts.append(codec.uppercased()) }
            }
            if core.flag(b + "external") { parts.append("外挂") }
            let name = parts.isEmpty ? "轨道 \(id)" : parts.joined(separator: " · ")
            let dv = type == "video" && (core.int(b + "dolby-vision-profile") ?? 0) > 0
            out.append(T(type: type, id: Int32(id), name: name, codec: codec.lowercased(), dv: dv))
        }
        return out
    }
    func mediaInfo() -> MediaInfo? {
        let w = core.int("video-params/w") ?? 0, h = core.int("video-params/h") ?? 0
        guard w > 0, h > 0 else { return nil }
        var m = MediaInfo()
        let tag = w >= 3200 || h >= 2000 ? " (4K)" : h >= 1000 || w >= 1900 ? " (1080p)" : h >= 700 ? " (720p)" : ""
        m.resolution = "\(w)×\(h)" + tag
        let gamma = (core.string("video-params/gamma") ?? "").lowercased()
        let n = Int(core.int("track-list/count") ?? 0)
        var dv = false
        func codecName(_ c: String) -> String {
            let map = ["hevc": "H.265", "h264": "H.264", "av1": "AV1", "vp9": "VP9", "mpeg2video": "MPEG-2", "vc1": "VC-1",
                       "truehd": "TrueHD", "eac3": "EAC3", "ac3": "AC3", "dts": "DTS", "aac": "AAC", "flac": "FLAC", "opus": "Opus",
                       "mp3": "MP3", "subrip": "SRT", "ass": "ASS", "hdmv_pgs_subtitle": "PGS", "dvd_subtitle": "VobSub", "mov_text": "TX3G", "webvtt": "WebVTT"]
            return map[c.lowercased()] ?? c.uppercased()
        }
        for i in 0..<n {
            let b = "track-list/\(i)/"
            guard let type = core.string(b + "type") else { continue }
            let codec = core.string(b + "codec") ?? ""
            let lang = core.string(b + "lang") ?? ""
            let title = core.string(b + "title") ?? ""
            switch type {
            case "video":
                if core.flag(b + "albumart") { continue }
                if m.codec.isEmpty { m.codec = codecName(codec) }
                if (core.int(b + "dolby-vision-profile") ?? 0) > 0 { dv = true }
                if let f = core.double(b + "demux-fps"), f > 0, m.fps.isEmpty { m.fps = String(format: "%.3g fps", f) }
            case "audio":
                let ch = core.int(b + "demux-channel-count") ?? 0
                let layout = ch == 8 ? "7.1" : ch == 6 ? "5.1" : ch == 2 ? "立体声" : ch == 1 ? "单声道" : ch > 0 ? "\(ch) 声道" : ""
                let sp = title.lowercased().contains("atmos") ? "Atmos" : title.lowercased().contains("dts:x") ? "DTS:X" : ""
                m.audios.append(.init(codec: codecName(codec), channels: layout, language: lang, title: title, spatial: sp))
            case "sub":
                m.subs.append(.init(language: lang, title: title, codec: codecName(codec), external: core.flag(b + "external")))
            default: break
            }
        }
        m.colorRange = dv ? "杜比视界" : gamma == "pq" ? "HDR10" : gamma == "hlg" ? "HLG" : "SDR"
        m.probed = true
        return m
    }
    var subtitleTracks: [TrackInfo] {
        let s = tracks().filter { $0.type == "sub" }
        return s.isEmpty ? [] : [TrackInfo(id: -1, name: "关闭")] + s.map { TrackInfo(id: $0.id, name: $0.name) }
    }
    var audioTracks: [TrackInfo] { tracks().filter { $0.type == "audio" }.map { TrackInfo(id: $0.id, name: $0.name) } }
    var currentSub: Int32 { Int32(core.int("sid") ?? -1) }
    var currentAudio: Int32 { Int32(core.int("aid") ?? -1) }
    func selectSub(_ id: Int32) { core.set("sid", id < 0 ? "no" : String(id)) }
    func selectAudio(_ id: Int32) { core.set("aid", id < 0 ? "no" : String(id)) }
    func selectSecondarySub(_ id: Int32) -> Bool { core.set("secondary-sid", id < 0 ? "no" : String(id)); return true }
    func setSubPosition(_ p: Double) -> Bool { core.set("sub-pos", String(Int(max(0, min(100, p)).rounded()))); return true }
    func setRate(_ r: Float) { core.set("speed", String(format: "%.2f", r)) }
    func setSubDelay(ms: Int) { core.set("sub-delay", String(format: "%.3f", Double(ms) / 1000)) }
    func addSubtitle(_ url: URL, select: Bool) {
        core.commandAsync(["sub-add", url.isFileURL ? url.path : url.absoluteString, select ? "select" : "auto"])
    }

    func applySubtitleStyle() {
        let st = SubtitleStyle.shared
        core.set("sub-font", st.vlcFontName)
        // sub-scale also enlarges ASS / embedded styled subs (sub-font-size only touched plain text ones)
        core.set("sub-font-size", "52")
        core.set("sub-scale", String(format: "%.2f", st.scale / 100))
        core.set("sub-color", String(format: "#%06X", st.color & 0xFFFFFF))
        core.set("sub-bold", st.bold ? "yes" : "no")
        core.set("sub-border-size", ["0", "1.5", "3", "4.5"][max(0, min(3, st.outline))])
        core.set("sub-border-color", "#000000")
        core.set("sub-pos", String(Int(max(0, min(100, st.position)).rounded())))
        // force: drop the file's own {\an8}/ASS placement so 字幕位置 always applies; scale keeps ASS styling
        core.set("sub-ass-override", st.forcePosition ? "force" : "scale")
        if st.background {
            core.set("sub-border-style", "background-box")
            core.set("sub-back-color", String(format: "#%02X000000", Int(st.backgroundOpacity * 255)))
        } else {
            core.set("sub-border-style", "outline-and-shadow")
        }
    }

    var audioBadge: String? {
        var best: String?
        for t in tracks() where t.type == "audio" {
            let a: String?
            switch t.codec {
            case "truehd", "mlp": a = "Dolby TrueHD"
            case "eac3": a = "Dolby Digital Plus"
            case "ac3": a = "Dolby Digital"
            case "dts": a = "DTS"
            default: a = nil
            }
            if let a, best == nil || a == "Dolby TrueHD" { best = a }
        }
        return best
    }
    var reportsDolbyVision: Bool { tracks().contains { $0.dv } }

    func stop() {
        core.command(["stop"])
        core.destroy()
    }
}
