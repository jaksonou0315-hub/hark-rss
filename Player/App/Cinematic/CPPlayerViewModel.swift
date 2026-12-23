import Foundation
import SwiftUI
import Combine

// MARK: - 1.23.255 Phase3 PlayerViewModel → 适配层
// 界面状态（控制层显隐、面板、自动隐藏、弹幕面板滑块…）照 Phase3；播放数据全部读自 CPPlaybackBackend（Hark 内核）。
// 原 Phase3 的 AVPlayer、示例剧集、示例弹幕、SRT 解析都去掉了：外挂字幕由内核自己渲染（VLC / MPV；系统内核会带字幕切到 MPV）。

@MainActor
final class CPPlayerViewModel: ObservableObject {
    let backend: CPPlaybackBackend
    let danmaku = DanmakuStore()
    private var sub: AnyCancellable?
    private var hideTask: Task<Void, Never>?

    @Published var controlsVisible = true
    @Published var activePanel: CPPlayerPanel?
    @Published var danmakuMode = "影院模式"
    @Published var locked = false
    @Published var levelHUD: String?
    /// 0 适应 / 1 填充 / 2 拉伸（Hark av.fill 为默认值）
    @Published var fillMode = UserDefaults.standard.integer(forKey: "av.fill")
    @Published var screenSize: CGSize = .zero
    /// 横屏 / 竖屏（Hark 旋转按钮；竖版视频自动竖屏）
    @Published var landscape = true
    /// Hark 自有设置页（字幕样式 / AI 翻译设置）用系统 sheet 打开，挂在播放页上（面板关掉也不会丢）
    @Published var sheet: CPSheet?
    @Published var showDanmakuSearch = false

    /// 电影名 / 剧名（媒体库条目），没有就用播放标题
    let movieTitle: String
    let isSeries: Bool

    init(backend: CPPlaybackBackend) {
        self.backend = backend
        let r = backend.request
        if let iid = r.itemId, let item = LibraryStore.shared.item(iid) {
            movieTitle = item.title
            isSeries = item.isTV
        } else {
            movieTitle = backend.displayTitle
            isSeries = backend.episodes.count > 1
        }
        sub = backend.changes.sink { [weak self] _ in self?.objectWillChange.send() }
    }

    // MARK: 播放数据（真实）
    var controller: PlayerController? { backend.controller }
    var isPlaying: Bool { backend.isPlaying }
    var isLoading: Bool { backend.isBuffering }
    var currentTime: Double { backend.currentSeconds }
    var duration: Double { backend.durationSeconds }
    var playbackRate: Float { backend.rate }
    var ended: Bool { backend.ended }
    var hasError: Bool { backend.errorText != nil }
    var episodes: [CPEpisode] { backend.episodes }
    var currentEpisode: CPEpisode? { episodes.first(where: \.isCurrent) }
    var selectedEpisodeID: String { currentEpisode?.id ?? "" }
    var currentTimeText: String { Self.timeString(currentTime) }
    var durationText: String { Self.timeString(duration) }
    var subtitleTrackOptions: [CPMediaTrackOption] { backend.subtitleTracks }
    var audioTrackOptions: [CPMediaTrackOption] { backend.audioTracks }
    var selectedSubtitleTrackID: Int? { backend.currentSubtitleID }
    var selectedAudioTrackID: Int? { backend.currentAudioID }

    /// Phase3 的 statusMessage = Hark 内核的 toast（错误优先）
    var statusMessage: String? {
        get { backend.errorText ?? backend.toast }
        set { backend.toast = newValue }
    }

    var subtitleStatus: String {
        if let c = controller, c.captioner.running { return "AI 实时字幕" }
        if let id = selectedSubtitleTrackID, let t = subtitleTrackOptions.first(where: { $0.id == id }) { return t.title }
        return subtitleTrackOptions.isEmpty ? "无字幕" : "关闭字幕"
    }
    var audioStatus: String {
        if let id = selectedAudioTrackID, let t = audioTrackOptions.first(where: { $0.id == id }) { return t.title }
        return "默认音轨"
    }

    // MARK: 播放源信息（真实）
    var sourceName: String {
        let r = backend.request
        return r.source.name.isEmpty ? r.source.kind.title : "\(r.source.name)（\(r.source.kind.title)）"
    }
    var sourceType: String {
        let r = backend.request
        if r.hls115 { return "115 HLS 转码" }
        if r.source.kind == .local { return "本地文件" }
        if r.source.kind.isMediaServer { return "媒体服务器" }
        return "网络媒体 · " + r.file.ext.uppercased()
    }
    var sourceResolution: String {
        let d = backend.videoDims
        guard d.width > 0, d.height > 0 else { return isLoading ? "读取中" : "未知" }
        return "\(Int(d.width)) × \(Int(d.height))"
    }
    var sourceCodec: String {
        if let q = backend.videoQuality, !q.codec.isEmpty { return q.codec }
        return isLoading ? "读取中" : "未知"
    }
    var resolutionLabel: String {
        guard let q = backend.videoQuality, !q.res.isEmpty else { return "" }
        return q.res == "4K" ? "4K" : q.res.replacingOccurrences(of: "p", with: "P")
    }
    /// 顶栏 HDR 位：真实动态范围（SDR 时不显示）
    var rangeLabel: String? {
        guard let r = backend.videoQuality?.range, !r.isEmpty, r != "SDR" else { return nil }
        return r == "杜比视界" ? "DOLBY VISION" : r
    }
    /// 顶栏 Dolby 位：真实杜比 / DTS 音频标识
    var audioBadgeLabel: String? {
        backend.mediaBadges.first { $0 != "杜比视界" && $0 != "HDR" && $0 != "HDR10" && $0 != "HLG" }
    }

    // MARK: 弹幕（Hark Danmaku.swift：dandanplay 兼容服务器）
    var danmakuEnabled: Bool {
        get { UserDefaults.standard.object(forKey: "dm.on") as? Bool ?? true }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: "dm.on") }
    }
    var danmakuOpacity: Double {
        get { UserDefaults.standard.object(forKey: "dm.opacity") as? Double ?? 1 }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: "dm.opacity") }
    }
    /// Phase3 字号（pt）↔ Hark dm.size 倍数（基准 22 pt）
    var danmakuFontSize: Double {
        get { (UserDefaults.standard.object(forKey: "dm.size") as? Double ?? 1) * 22 }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue / 22, forKey: "dm.size") }
    }
    var danmakuSpeed: Double {
        get { UserDefaults.standard.object(forKey: "dm.speed") as? Double ?? 1 }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: "dm.speed") }
    }
    /// 弹幕渲染层只在评论变化时读一次外观设置；外观一变就重建它
    var danmakuLookKey: String {
        String(format: "%.2f-%.0f-%.1f", danmakuOpacity, danmakuFontSize, danmakuSpeed)
    }
    /// 顺序播放 = Hark「自动播放下一集」
    var isSequentialPlayback: Bool {
        get { PlayerPrefs.autoNext }
        set { objectWillChange.send(); UserDefaults.standard.set(newValue, forKey: "play.autoNext") }
    }

    // MARK: 控制
    func togglePlayback() {
        backend.togglePlayback()
        if backend.isPlaying {
            scheduleAutoHide()
        } else {
            controlsVisible = true
            hideTask?.cancel()
        }
    }

    func seek(to value: Double) {
        backend.seek(toSeconds: value)
        scheduleAutoHide()
    }

    func skip(_ seconds: Double) {
        backend.skip(seconds: seconds)
        scheduleAutoHide()
    }

    func setRate(_ rate: Float) {
        backend.setRate(min(max(rate, 0.5), 2.0))
    }

    func loadEpisode(_ episode: CPEpisode) {
        activePanel = nil
        guard !episode.isCurrent else { return }
        backend.playEpisode(episode.id)
    }

    func selectSubtitleTrack(_ id: Int?) {
        backend.selectSubtitle(id)
    }

    func selectAudioTrack(_ id: Int) {
        backend.selectAudio(id)
    }

    func setFill(_ mode: Int) {
        fillMode = mode
        backend.applyFill(mode, screen: screenSize)
    }

    func rotate() {
        landscape.toggle()
        applyOrientation()
        scheduleAutoHide()
    }

    /// 785 跟随设备旋转（ctl.followRotation，默认关保以前的锁定行为，设置里打开才跟随）：开 = 横竖都跟随设备（进播放页/点旋转/竖版视频时才强制方向，
    /// 之后转手机就跟着转）；关 = 锁在当前横/竖轴（左右横屏之间仍可翻），竖屏只能用旋转或竖版视频进入。
    /// force=false（切回 App）时跟随开着不强制，免得把用户已转好的方向拽回去；关着照旧强制回锁定方向。
    func applyOrientation(force: Bool = true) {
        let follow = UserDefaults.standard.object(forKey: "ctl.followRotation") as? Bool ?? false   // 785 默认关保现状
        let mask: UIInterfaceOrientationMask = follow ? .allButUpsideDown : (landscape ? .landscape : .portrait)
        let forced: UIInterfaceOrientationMask? = (follow && !force) ? nil : (landscape ? .landscapeRight : .portrait)
        OrientationLock.set(mask, force: forced)
    }

    func togglePanel(_ panel: CPPlayerPanel) {
        activePanel = activePanel == panel ? nil : panel
        controlsVisible = true
        hideTask?.cancel()
    }

    func showControls() {
        controlsVisible = true
        scheduleAutoHide()
    }

    func scheduleAutoHide() {
        hideTask?.cancel()
        guard isPlaying || locked, activePanel == nil else { return }
        let after = UserDefaults.standard.object(forKey: "ctl.hide") as? Double ?? 4
        hideTask = Task { [weak self] in
            try? await Task.sleep(for: .seconds(max(1, after)))
            guard let self, !Task.isCancelled, self.isPlaying || self.locked, self.activePanel == nil else { return }
            withAnimation(.easeOut(duration: 0.25)) {
                self.controlsVisible = false
            }
        }
    }

    func closePanel() {
        activePanel = nil
        scheduleAutoHide()
    }

    /// 「适应屏幕」时画面上下（或左右）的黑边，弹幕放在画面上而不是黑边上
    var videoInset: CGSize {
        let d = backend.videoDims
        let W = screenSize.width, H = screenSize.height
        guard fillMode == 0, d.width > 0, d.height > 0, W > 0, H > 0 else { return .zero }
        let va = d.width / d.height, sa = W / H
        if va > sa { return CGSize(width: 0, height: max(0, (H - W / va) / 2)) }
        return CGSize(width: max(0, (W - H * va) / 2), height: 0)
    }

    static func timeString(_ value: Double) -> String {
        let total = max(0, Int(value.isFinite ? value : 0))
        let hours = total / 3600
        let minutes = (total % 3600) / 60
        let seconds = total % 60
        return hours > 0
            ? String(format: "%d:%02d:%02d", hours, minutes, seconds)
            : String(format: "%02d:%02d", minutes, seconds)
    }
}
