import Foundation
import UIKit
import AVFoundation

/// AVPlayerLayer-backed view.
final class AVPlayerHostView: UIView {
    override class var layerClass: AnyClass { AVPlayerLayer.self }
    var playerLayer: AVPlayerLayer { layer as! AVPlayerLayer }
}

/// Apple-native engine (AVPlayer) behind our own player UI, so MP4/MOV, remuxed MKV and the 115 HLS transcode
/// get the same controls as MPV/VLC (rotation, swipe for next episode, panels…). Replaces AVPlayerViewController.
/// Dolby Vision / HDR10 / Atmos come from AVFoundation itself.
final class AVEngine: MediaEngine {
    let player = AVPlayer()
    private let host = AVPlayerHostView()
    let remux: Bool
    let hls: Bool
    private var remuxId: String?
    private var item: AVPlayerItem?
    private var asset: AVURLAsset?
    private var ended = false
    private var opened = false
    private var endObs: NSObjectProtocol?
    private(set) var errorText: String?
    /// AVPlayer cannot draw / open this file: the controller hands it to MPV/VLC
    private(set) var needsFallback = false
    private var badge: String?
    private var dv = false
    private var stopped = false

    init(remux: Bool, hls: Bool) {
        self.remux = remux; self.hls = hls
        host.backgroundColor = .black
        host.playerLayer.player = player
        host.playerLayer.videoGravity = .resizeAspect
        player.appliesMediaSelectionCriteriaAutomatically = true
        player.allowsExternalPlayback = true
    }

    var view: UIView { host }
    var name: String { remux ? "AVPlayer（转封装）" : "AVPlayer" }

    func open(_ p: PlayableMedia) {
        try? AVAudioSession.sharedInstance().setCategory(.playback, mode: .moviePlayback, policy: .longFormVideo)
        try? AVAudioSession.sharedInstance().setActive(true)
        Task { @MainActor in await self.load(p) }
    }

    @MainActor private func load(_ p: PlayableMedia) async {
        let a: AVURLAsset
        if remux {
            do {
                let (local, rid) = try await RemuxServer.shared.open(url: p.url, headers: p.headers)
                remuxId = rid
                guard !stopped else { RemuxServer.shared.close(rid); return }
                a = AVURLAsset(url: local)
            } catch { fallback(error.localizedDescription); return }
        } else {
            var opts: [String: Any] = [:]
            if !p.headers.isEmpty { opts["AVURLAssetHTTPHeaderFieldsKey"] = p.headers }
            if let ua = p.headers.first(where: { $0.key.lowercased() == "user-agent" })?.value { opts[AVURLAssetHTTPUserAgentKey] = ua }
            // AVFoundation drops a Cookie in the header dict; pass it as cookies too (115's CDN refuses requests without them)
            if let ck = p.headers.first(where: { $0.key.lowercased() == "cookie" })?.value, let h = p.url.host {
                let domains = hls ? [h, ".115.com"] : [h]
                let cookies: [HTTPCookie] = ck.split(separator: ";").flatMap { part -> [HTTPCookie] in
                    let kv = part.split(separator: "=", maxSplits: 1).map { $0.trimmingCharacters(in: .whitespaces) }
                    guard kv.count == 2, !kv[0].isEmpty else { return [] }
                    return domains.compactMap { HTTPCookie(properties: [.name: kv[0], .value: kv[1], .domain: $0, .path: "/", .secure: "TRUE"]) }
                }
                if !cookies.isEmpty { opts[AVURLAssetHTTPCookiesKey] = cookies }
            }
            a = AVURLAsset(url: p.url, options: opts)
            if !hls, await NativePlayerModel.videoUndrawable(a) { fallback("苹果内核无法解码这个视频"); return }
        }
        guard !stopped else { return }
        asset = a
        let it = AVPlayerItem(asset: a)
        it.textStyleRules = SubtitleStyle.shared.avTextStyleRules
        item = it
        endObs = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: it, queue: .main) { [weak self] _ in self?.ended = true }
        player.replaceCurrentItem(with: it)
        opened = true
        player.play()
        watchPicture(it, a)
        let b = await DolbyBadges.inspect(a)
        dv = b.contains("杜比视界")
        badge = b.first { $0 != "杜比视界" && $0 != "HDR10" && $0 != "HDR" && $0 != "HLG" }
    }

    @MainActor private func fallback(_ why: String) {
        if hls { errorText = "115 转码版本也播放失败：" + why; return }
        errorText = why
        needsFallback = true
    }

    /// Audio running but no frame size after a few seconds → no picture: hand over to MPV/VLC.
    @MainActor private func watchPicture(_ it: AVPlayerItem, _ a: AVURLAsset) {
        Task { @MainActor [weak self] in
            for _ in 0..<(self?.remux == true ? 15 : 8) {
                try? await Task.sleep(nanoseconds: 1_000_000_000)
                guard let self, !self.stopped else { return }
                if it.status == .failed { self.fallback(it.error?.localizedDescription ?? "无法播放"); return }
                if it.presentationSize.width > 0 { return }
            }
            guard let self, !self.stopped else { return }
            var hasVideo = self.remux
            if !hasVideo { hasVideo = ((try? await a.loadTracks(withMediaType: .video)) ?? []).isEmpty == false }
            if hasVideo, it.presentationSize.width == 0, self.player.currentTime().seconds > 0.5 || it.status == .failed {
                self.fallback("没有画面")
            }
        }
    }

    func play() { player.play() }
    func pause() { player.pause() }
    var isPlaying: Bool { player.timeControlStatus == .playing }
    var state: EngineState {
        if errorText != nil || item?.status == .failed { return .error }
        if ended { return .ended }
        guard opened, let it = item, it.status == .readyToPlay else { return .opening }
        if player.timeControlStatus == .waitingToPlayAtSpecifiedRate { return .buffering }
        return player.timeControlStatus == .paused ? .paused : .playing
    }
    var timeMs: Int32 {
        let s = player.currentTime().seconds
        return s.isFinite ? Int32(s * 1000) : 0
    }
    var lengthMs: Int32 {
        let d = item?.duration.seconds ?? 0
        return d.isFinite && d > 0 ? Int32(d * 1000) : 0
    }
    var position: Float { lengthMs > 0 ? Float(timeMs) / Float(lengthMs) : 0 }
    func seek(position: Float) { seek(ms: Int32(Float(lengthMs) * max(0, min(1, position)))) }
    func seek(ms: Int32) {
        ended = false
        player.seek(to: CMTime(value: CMTimeValue(max(0, ms)), timescale: 1000), toleranceBefore: .zero, toleranceAfter: .zero)
    }
    func jump(seconds: Int32) { seek(ms: timeMs + seconds * 1000) }

    // tracks: index inside the media selection group; -1 = off
    private func group(_ c: AVMediaCharacteristic) -> AVMediaSelectionGroup? {
        guard let a = asset else { return nil }
        return a.mediaSelectionGroup(forMediaCharacteristic: c)
    }
    private static func label(_ o: AVMediaSelectionOption, _ i: Int) -> String {
        let n = o.displayName
        return n.isEmpty ? "轨道 \(i + 1)" : n
    }
    var subtitleTracks: [TrackInfo] {
        guard let g = group(.legible) else { return [] }
        return [TrackInfo(id: -1, name: "关闭")] + g.options.enumerated().map { TrackInfo(id: Int32($0.offset), name: Self.label($0.element, $0.offset)) }
    }
    var audioTracks: [TrackInfo] {
        guard let g = group(.audible) else { return [] }
        return g.options.enumerated().map { TrackInfo(id: Int32($0.offset), name: Self.label($0.element, $0.offset)) }
    }
    private func current(_ c: AVMediaCharacteristic) -> Int32 {
        guard let g = group(c), let it = item, let o = it.currentMediaSelection.selectedMediaOption(in: g),
              let i = g.options.firstIndex(of: o) else { return -1 }
        return Int32(i)
    }
    var currentSub: Int32 { current(.legible) }
    var currentAudio: Int32 { current(.audible) }
    func selectSub(_ id: Int32) {
        guard let g = group(.legible), let it = item else { return }
        it.select(id >= 0 && Int(id) < g.options.count ? g.options[Int(id)] : nil, in: g)
    }
    func selectAudio(_ id: Int32) {
        guard let g = group(.audible), let it = item, id >= 0, Int(id) < g.options.count else { return }
        it.select(g.options[Int(id)], in: g)
    }
    func setRate(_ r: Float) { player.defaultRate = r; if player.rate != 0 { player.rate = r } }
    func setSubDelay(ms: Int) {}
    /// AVPlayer has no sidecar subtitle API; external files are shown by our own overlay where supported
    func addSubtitle(_ url: URL, select: Bool) {}
    /// 888 苹果内核样式实时真生效（textStyleRules 下发即变，无需重建）；
    /// 塌缩在 SubtitleStyle.avTextStyleRules：粗细两档、描边三档（中=粗），样式页明说。
    /// item 未建时不丢：load 建 item 时读当前样式。位置/延迟本内核不支持（上层已禁用/明说）。
    func applySubtitleStyle() { item?.textStyleRules = SubtitleStyle.shared.avTextStyleRules }
    var audioBadge: String? { badge }
    var reportsDolbyVision: Bool { dv }

    func setFill(_ mode: Int) {
        host.playerLayer.videoGravity = mode == 1 ? .resizeAspectFill : (mode == 2 ? .resize : .resizeAspect)
    }

    /// 840 原生内核截图：从 asset 取当前时刻帧存相册
    func snapshot840(_ done: @escaping @MainActor (Bool) -> Void) {
        guard let asset else { done(false); return }
        Snapshot840.save(asset: asset, at: player.currentTime(), done: done)
    }
    var videoDims: CGSize { item?.presentationSize ?? .zero }

    func stop() {
        guard !stopped else { return }
        stopped = true
        if let endObs { NotificationCenter.default.removeObserver(endObs) }
        endObs = nil
        player.pause()
        player.replaceCurrentItem(with: nil)
        if let rid = remuxId { RemuxServer.shared.close(rid); remuxId = nil }
    }
}
