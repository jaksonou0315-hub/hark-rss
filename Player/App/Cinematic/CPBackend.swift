import Foundation
import SwiftUI
import UIKit
import AVFoundation
import Combine

// MARK: - 1.23.255 Phase3 界面 → Hark 播放内核的适配层
// Phase3 的 PlayerViewModel 原来自己建 AVPlayer；这里改成一个协议，界面只认它：
//  · CPControllerBackend：包 PlayerController（VLC / MPV / AVEngine 三个内核都在它里面，入口用的就是这一个）
//  · CPNativeBackend：包 NativePlayerModel（纯 AVPlayer 路径），同一套界面也能驱动
// 内核本身（PlayerController / NativePlayerModel / 各 Engine）一行没改。

@MainActor
protocol CPPlaybackBackend: AnyObject {
    var request: PlayRequest { get }
    /// 内核状态一变就发（界面据此刷新）
    var changes: AnyPublisher<Void, Never> { get }
    var videoView: UIView { get }
    var engineName: String { get }
    var displayTitle: String { get }

    var isPlaying: Bool { get }
    var isBuffering: Bool { get }
    var currentSeconds: Double { get }
    var durationSeconds: Double { get }
    var rate: Float { get }
    var errorText: String? { get }
    var toast: String? { get set }
    var ended: Bool { get }

    var subtitleTracks: [CPMediaTrackOption] { get }
    var audioTracks: [CPMediaTrackOption] { get }
    var currentSubtitleID: Int? { get }
    var currentAudioID: Int? { get }

    var videoDims: CGSize { get }
    var videoQuality: PlayerController.VideoQuality? { get }
    /// 杜比视界 / 杜比全景声 / Dolby Digital Plus …（DolbyBadges 检测结果）
    var mediaBadges: [String] { get }
    /// 例：「沉浸声 · DD+ 5.1」（来自 PlayerController.infoPill）
    var audioSummary: String { get }

    var episodes: [CPEpisode] { get }
    var hasNext: Bool { get }
    var hasPrev: Bool { get }

    func start() async
    func stop()
    func togglePlayback()
    func seek(toSeconds s: Double)
    func skip(seconds: Double)
    func setRate(_ r: Float)
    func selectSubtitle(_ id: Int?)
    func selectAudio(_ id: Int)
    /// 0 适应 / 1 填充 / 2 拉伸
    func applyFill(_ mode: Int, screen: CGSize)
    /// 840 更多面板：定时关闭到点暂停 / 播完本集停住不自动下一集 / 截图存相册
    func pausePlayback840()
    var sleepStopAtEnd840: Bool { get set }
    func saveSnapshot840(_ done: @escaping @MainActor (Bool) -> Void)
    func playEpisode(_ id: String)
    func playNext()
    func playPrev()
    /// 切集 / 换内核时由界面接住，重建播放页
    var onSwitch: ((PlayRequest) -> Void)? { get set }

    /// Hark 独有功能（外挂 / 在线字幕、AI 字幕与翻译、副字幕、片头片尾、截图、画中画…）只在 PlayerController 路径上有
    var controller: PlayerController? { get }
}

// MARK: - PlayerController（VLC / MPV / AVEngine）

@MainActor
final class CPControllerBackend: CPPlaybackBackend {
    let c: PlayerController
    let episodes: [CPEpisode]
    private let entries: [String: PlayRequest]

    init(_ c: PlayerController) {
        self.c = c
        var map: [String: PlayRequest] = [:]
        var list: [CPEpisode] = []
        let all = c.episodes
        var perSeasonCount904: [Int: Int] = [:]
        for e in all {
            map[e.id] = e.request
            let provider = SourceStore.shared.provider(for: e.request.source)
            let key = provider.resumeKey(e.request.file)
            let ms = Resume.get(key), total = Resume.total(key)
            let progress = total > 0 ? min(1, max(0, Double(ms) / Double(total))) : 0
            // 904 集号用真实 episode，不再从标题抠数字/全局序号（第2季第1集曾显示 13.）
            perSeasonCount904[e.season899, default: 0] += 1
            let num = e.episode904 ?? perSeasonCount904[e.season899] ?? 1
            list.append(CPEpisode(id: e.id, season: Self.seasonText(e.subtitle), number: num, title: e.title,
                                  thumbnailURL: e.still, backdropURL: e.backdrop, posterURL: e.poster,
                                  watchedProgress: progress, isWatched: ItemMarks.shared.watched.contains(key) && ms == 0,
                                  isCurrent: e.current, seasonNumber899: e.season899,
                                  duration899: total > 0 ? Double(total) / 1000 : nil,
                                  synopsis899: e.synopsis899, resumeKey904: key))
        }
        episodes = list
        entries = map
    }

    private static func seasonText(_ s: String) -> String {
        if let r = s.range(of: "季") { return String(s[..<r.upperBound]) }
        return ""
    }

    var request: PlayRequest { c.request }
    var changes: AnyPublisher<Void, Never> { c.objectWillChange.eraseToAnyPublisher() }
    var videoView: UIView { c.videoView }
    var engineName: String { c.engine.name }
    var displayTitle: String { c.title }
    var isPlaying: Bool { c.isPlaying }
    var isBuffering: Bool { c.buffering && c.errorText == nil }
    var currentSeconds: Double { Double(c.timeMs) / 1000 }
    var durationSeconds: Double { Double(c.lengthMs) / 1000 }
    var rate: Float { c.rate }
    var errorText: String? { c.errorText }
    var toast: String? {
        get { c.toast }
        set { c.toast = newValue }
    }
    var ended: Bool { c.ended }

    private func usable(_ t: TrackInfo) -> Bool { t.id >= 0 && t.name != "关闭" && t.name != "Disable" }
    var subtitleTracks: [CPMediaTrackOption] {
        c.subtitleTracks.filter(usable).map { t in
            CPMediaTrackOption(id: Int(t.id), title: t.name, language: isExternal(t) ? "外挂" : "内封")
        }
    }
    var audioTracks: [CPMediaTrackOption] {
        c.audioTracks.filter { $0.id >= 0 }.map { t in
            CPMediaTrackOption(id: Int(t.id), title: TrackSheet.audioTitle(t.name), language: TrackSheet.audioDetail(t.name) ?? "")
        }
    }
    /// 与 TrackSheet.isExternal 相同的判断：从文件加载的字幕（外挂 / 导入 / 在线 / AI 译）按文件名匹配
    private func isExternal(_ t: TrackInfo) -> Bool {
        if t.name.hasSuffix("外挂") { return true }
        return c.loadedSubs.contains { s in
            let stem = (s.name as NSString).deletingPathExtension
            return t.name == s.name || (!stem.isEmpty && t.name.contains(stem)) || t.name.contains(s.url.deletingPathExtension().lastPathComponent)
        }
    }
    var currentSubtitleID: Int? { c.currentSub >= 0 ? Int(c.currentSub) : nil }
    var currentAudioID: Int? { c.currentAudio >= 0 ? Int(c.currentAudio) : nil }

    var videoDims: CGSize { c.engine.videoDims }
    var videoQuality: PlayerController.VideoQuality? { c.videoQuality }
    var mediaBadges: [String] { c.mediaBadges }
    var audioSummary: String {
        guard let p = c.infoPill else { return "" }
        return [p.audio, p.audioSub].filter { !$0.isEmpty }.joined(separator: " · ")
    }

    var hasNext: Bool { c.nextRequest != nil }
    var hasPrev: Bool { c.prevRequest != nil }

    var onSwitch: ((PlayRequest) -> Void)? {
        get { c.onNext }
        set { c.onNext = newValue }
    }

    func start() async {
        await c.start()
        c.setupPiP()
    }
    func stop() { c.stop() }
    func togglePlayback() { c.toggle() }
    func seek(toSeconds s: Double) {
        guard c.lengthMs > 0 else { return }
        c.seek(Float(max(0, min(1, s * 1000 / Double(c.lengthMs)))))
    }
    func skip(seconds: Double) { c.skip(Int32(seconds.rounded())) }
    func setRate(_ r: Float) { c.setRate(r) }
    func selectSubtitle(_ id: Int?) { c.selectSub(id.map { Int32($0) } ?? -1) }
    func selectAudio(_ id: Int) { c.selectAudio(Int32(id)) }
    func applyFill(_ mode: Int, screen: CGSize) { c.engine.applyFill(mode, screen: screen) }
    /// 840 更多面板：定时关闭到点暂停 / 播完本集停住不自动下一集 / 截图存相册
    func pausePlayback840() { c.pausePlayback840() }
    var sleepStopAtEnd840: Bool {
        get { c.sleepStopAtEnd840 }
        set { c.sleepStopAtEnd840 = newValue }
    }
    func saveSnapshot840(_ done: @escaping @MainActor (Bool) -> Void) { c.engine.saveSnapshot(done) }
    func playEpisode(_ id: String) {
        guard let r = entries[id], let f = c.onNext else { return }
        f(r)
    }
    func playNext() { c.playNext() }
    func playPrev() { c.playPrev() }

    var controller: PlayerController? { c }
}

// MARK: - NativePlayerModel（纯 AVPlayer）

@MainActor
final class CPNativeBackend: ObservableObject, CPPlaybackBackend {
    let m: NativePlayerModel
    private let host = AVPlayerHostView()
    private var timeObs: Any?
    private var endObs: NSObjectProtocol?
    @Published private(set) var currentSeconds: Double = 0
    @Published private(set) var durationSeconds: Double = 0
    @Published private(set) var isPlaying = false
    @Published private(set) var isBuffering = true
    @Published private(set) var rate: Float = 1
    @Published var toast: String? = nil
    @Published private(set) var ended = false
    @Published private(set) var subtitleTracks: [CPMediaTrackOption] = []
    @Published private(set) var audioTracks: [CPMediaTrackOption] = []
    @Published private(set) var currentSubtitleID: Int? = nil
    @Published private(set) var currentAudioID: Int? = nil
    let episodes: [CPEpisode]
    private let next: PlayRequest?
    var onSwitch: ((PlayRequest) -> Void)?
    var sleepStopAtEnd840 = false   // 840 播完本集停住

    init(_ m: NativePlayerModel) {
        self.m = m
        let r = m.request
        episodes = [CPEpisode(id: r.fileId ?? r.file.id, season: "", number: 1, title: r.title ?? r.file.baseName,
                              thumbnailURL: nil, watchedProgress: 0, isWatched: false, isCurrent: true)]
        next = PlayerController.findNext(r)
        host.backgroundColor = .black
        host.playerLayer.player = m.player
        host.playerLayer.videoGravity = .resizeAspect
    }

    var request: PlayRequest { m.request }
    var changes: AnyPublisher<Void, Never> {
        objectWillChange.merge(with: m.objectWillChange).eraseToAnyPublisher()
    }
    var videoView: UIView { host }
    var engineName: String { m.remux ? "AVPlayer（转封装）" : "AVPlayer" }
    var displayTitle: String { m.request.title ?? m.request.file.baseName }
    var errorText: String? { m.errorText }

    var videoDims: CGSize { m.player.currentItem?.presentationSize ?? .zero }
    var videoQuality: PlayerController.VideoQuality? {
        let d = videoDims
        guard d.width > 0 else { return nil }
        let h = Int(min(d.width, d.height))
        let res = h >= 2000 ? "4K" : h >= 1000 ? "1080p" : h >= 700 ? "720p" : "\(h)p"
        let range = m.badges.contains("杜比视界") ? "杜比视界" : (m.badges.contains("HDR") ? "HDR" : "SDR")
        return PlayerController.VideoQuality(res: res, range: range, codec: "")
    }
    var mediaBadges: [String] { m.badges }
    var audioSummary: String { m.badges.first { $0 != "杜比视界" && $0 != "HDR" } ?? "" }
    var hasNext: Bool { next != nil }
    var hasPrev: Bool { false }

    func start() async {
        startObserving()
        await m.start()
        await loadTracks()
    }

    private func startObserving() {
        guard timeObs == nil else { return }
        timeObs = m.player.addPeriodicTimeObserver(forInterval: CMTime(seconds: 0.4, preferredTimescale: 600), queue: .main) { [weak self] t in
            MainActor.assumeIsolated { self?.tick(t) }
        }
        endObs = NotificationCenter.default.addObserver(forName: .AVPlayerItemDidPlayToEndTime, object: nil, queue: .main) { [weak self] n in
            MainActor.assumeIsolated {
                guard let self, (n.object as? AVPlayerItem) === self.m.player.currentItem else { return }
                self.ended = true
                if self.sleepStopAtEnd840 {
                    self.sleepStopAtEnd840 = false
                    self.m.player.pause(); self.isPlaying = false
                    self.toast = "定时关闭：已播完本集"
                } else if PlayerPrefs.autoNext, let r = self.next, let f = self.onSwitch { f(r) }
            }
        }
    }

    private func tick(_ t: CMTime) {
        let s = t.seconds
        if s.isFinite, abs(s - currentSeconds) > 0.05 { currentSeconds = max(0, s) }
        let d = m.player.currentItem?.duration.seconds ?? 0
        if d.isFinite, d > 0, d != durationSeconds { durationSeconds = d }
        let playing = m.player.timeControlStatus == .playing
        if playing != isPlaying { isPlaying = playing }
        let buf = m.player.timeControlStatus == .waitingToPlayAtSpecifiedRate || m.player.currentItem?.status != .readyToPlay
        if buf != isBuffering { isBuffering = buf }
    }

    private func loadTracks() async {
        guard let item = m.player.currentItem else { return }
        let asset = item.asset
        if let g = try? await asset.loadMediaSelectionGroup(for: .legible) {
            subtitleTracks = g.options.enumerated().map { CPMediaTrackOption(id: $0.offset, title: $0.element.displayName, language: $0.element.locale?.identifier ?? "内封") }
            if let o = item.currentMediaSelection.selectedMediaOption(in: g) { currentSubtitleID = g.options.firstIndex(of: o) }
        }
        if let g = try? await asset.loadMediaSelectionGroup(for: .audible) {
            audioTracks = g.options.enumerated().map { CPMediaTrackOption(id: $0.offset, title: $0.element.displayName, language: $0.element.locale?.identifier ?? "") }
            if let o = item.currentMediaSelection.selectedMediaOption(in: g) { currentAudioID = g.options.firstIndex(of: o) }
        }
    }

    func stop() {
        if let timeObs { m.player.removeTimeObserver(timeObs) }
        if let endObs { NotificationCenter.default.removeObserver(endObs) }
        timeObs = nil; endObs = nil
        m.stop()
    }
    func togglePlayback() {
        if m.player.timeControlStatus == .playing { m.player.pause(); isPlaying = false }
        else {
            if ended { m.player.seek(to: .zero); ended = false }
            m.player.playImmediately(atRate: rate); isPlaying = true
        }
    }
    func seek(toSeconds s: Double) {
        let upper = durationSeconds > 0 ? durationSeconds : max(s, 0)
        let target = min(max(s, 0), upper)
        ended = false
        m.player.seek(to: CMTime(seconds: target, preferredTimescale: 600), toleranceBefore: .zero, toleranceAfter: .zero)
        currentSeconds = target
    }
    func skip(seconds: Double) { seek(toSeconds: currentSeconds + seconds) }
    func setRate(_ r: Float) {
        rate = r
        m.player.defaultRate = r
        if m.player.rate != 0 { m.player.rate = r }
    }
    func selectSubtitle(_ id: Int?) {
        guard let item = m.player.currentItem, let g = item.asset.mediaSelectionGroup(forMediaCharacteristic: .legible) else { return }
        item.select(id.flatMap { g.options.indices.contains($0) ? g.options[$0] : nil }, in: g)
        currentSubtitleID = id
    }
    func selectAudio(_ id: Int) {
        guard let item = m.player.currentItem, let g = item.asset.mediaSelectionGroup(forMediaCharacteristic: .audible),
              g.options.indices.contains(id) else { return }
        item.select(g.options[id], in: g)
        currentAudioID = id
    }
    func applyFill(_ mode: Int, screen: CGSize) {
        host.playerLayer.videoGravity = mode == 1 ? .resizeAspectFill : (mode == 2 ? .resize : .resizeAspect)
    }
    /// 840 更多面板：定时关闭到点暂停 / 播完本集停住不自动下一集 / 截图存相册
    func pausePlayback840() { m.player.pause(); isPlaying = false }
    func saveSnapshot840(_ done: @escaping @MainActor (Bool) -> Void) {
        guard let item = m.player.currentItem else { done(false); return }
        Snapshot840.save(asset: item.asset, at: m.player.currentTime(), done: done)
    }
    func playEpisode(_ id: String) {}
    func playNext() {
        guard let r = next, let f = onSwitch else { toast = "没有下一集了"; return }
        f(r)
    }
    func playPrev() {}

    var controller: PlayerController? { nil }
}
