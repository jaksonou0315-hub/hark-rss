import Foundation
import SwiftUI
import UIKit
import Combine

// MARK: - 1.23.255 Phase3 界面 → Hark 播放内核的适配层
// Phase3 的 PlayerViewModel 原来自己建 AVPlayer；这里改成一个协议，界面只认它：
//  · CPControllerBackend：包 PlayerController（VLC / MPV / AVEngine 三个内核都在它里面，入口用的就是这一个）
// 1017 M11 原 CPNativeBackend（包 NativePlayerModel）零调用已删；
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

    var controller: PlayerController? { c }
}

// 1017 M11 CPNativeBackend 已删（全仓零调用；NativePlayerModel 本体保留，
// AVEngine 仍用其静态 videoUndrawable，入口恒走 CPControllerBackend）
