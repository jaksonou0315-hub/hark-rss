import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

@MainActor
final class PlayerViewModel: ObservableObject {
    @Published var isPlaying = false
    @Published var controlsVisible = true
    @Published var showAI = false
    @Published var activeSheet: PlayerSheet?
    @Published var currentTime: Double = 0
    @Published var duration: Double = 0

    // Danmaku controls
    @Published var danmakuEnabled = true
    @Published var danmakuStyle: DanmakuStyle = .cinematic
    @Published var danmakuOpacity = 0.72
    @Published var danmakuFontSize = 20.0
    @Published var danmakuSpeed = 1.0
    @Published var danmakuVerticalDensity = 0.55
    @Published var danmakuTimeOffset = 0.0
    @Published var selectedDanmakuSources = Set(DanmakuSource.allCases)
    @Published var blockedKeywords: [String] = ["剧透", "广告"]
    @Published var newBlockedKeyword = ""
    @Published var danmakuSearchText = ""
    @Published var danmakuSearchSource: DanmakuSource?
    @Published var danmakuSearchResults: [DanmakuMessage] = []

    // Subtitle controls
    @Published var subtitleTracks: [SubtitleTrack] = []
    @Published var audioTracks: [AudioTrack] = []
    @Published var selectedSubtitleTrackID: String?
    @Published var selectedAudioTrackID: String?
    @Published var subtitleMode: SubtitleDisplayMode = .bilingual
    @Published var translationMode: SubtitleTranslationMode = .off
    @Published var liveCaptionEnabled = false
    @Published var subtitleFontSize = 23.0
    @Published var subtitleVerticalOffset = 0.13
    @Published var subtitleDelay = 0.0
    @Published var subtitleSearchText = ""
    @Published var externalSubtitles: [SubtitleCue] = []
    @Published var subtitleSearchResults: [SubtitleCue] = []
    @Published var showSubtitleImporter = false

    // AI and media info
    @Published var aiQuestion = ""
    @Published var aiMessages: [(isUser: Bool, text: String)] = [
        (false, "你好，我是 AI 观影助手。可以解释当前剧情、角色关系和台词。")
    ]
    @Published var aiLoading = false
    @Published var mediaInfo = MediaInfo()
    @Published var playbackRate: Float = 1.0
    @Published var statusMessage: String?

    let player = AVPlayer()
    let movieTitle = "你的名字。"
    let episodeTitle = "第 1 集"

    private var timeObserver: Any?
    private var legibleGroup: AVMediaSelectionGroup?
    private var audibleGroup: AVMediaSelectionGroup?

    // Replace with your own stream URL.
    private let mediaURLString = "https://test-streams.mux.dev/x36xhzz/x36xhzz.m3u8"

    // Demo content. Replace with your own community/external danmaku adapters.
    let danmaku: [DanmakuMessage] = [
        .init(id: "d1", text: "这个画面太美了 ❤️", time: 2, source: .community, userName: "星空", likes: 128, colorHex: "FFFFFF"),
        .init(id: "d2", text: "好经典啊！", time: 5, source: .external, userName: "Mika", likes: 86, colorHex: "FFFFFF"),
        .init(id: "d3", text: "泪目了……", time: 8, source: .community, userName: "小雨", likes: 230, colorHex: "D9A7FF"),
        .init(id: "d4", text: "青春啊 ✨", time: 11, source: .external, userName: "匿名", likes: 65, colorHex: "FFFFFF"),
        .init(id: "d5", text: "三叶太好看了吧！", time: 15, source: .community, userName: "山风", likes: 91, colorHex: "FFFFFF"),
        .init(id: "d6", text: "铃芽！ ❤️", time: 19, source: .external, userName: "Aki", likes: 177, colorHex: "FF8DAA"),
        .init(id: "d7", text: "来啦来啦！", time: 23, source: .community, userName: "Momo", likes: 43, colorHex: "FFFFFF")
    ]

    init() {
        if let url = URL(string: mediaURLString) {
            player.replaceCurrentItem(with: AVPlayerItem(url: url))
        }
        addTimeObserver()
        Task { await loadMediaTracks() }
    }

    deinit {
        if let timeObserver { player.removeTimeObserver(timeObserver) }
    }

    var filteredDanmaku: [DanmakuMessage] {
        danmaku.filter { item in
            selectedDanmakuSources.contains(item.source) &&
            !blockedKeywords.contains(where: { !$0.isEmpty && item.text.localizedCaseInsensitiveContains($0) })
        }
    }

    var visibleSubtitle: SubtitleCue? {
        let time = currentTime - subtitleDelay
        return externalSubtitles.first { time >= $0.start && time <= $0.end }
    }

    func togglePlayback() {
        if isPlaying { player.pause() } else { player.playImmediately(atRate: playbackRate) }
        isPlaying.toggle()
    }

    func seek(to seconds: Double) {
        let target = max(0, min(seconds, duration > 0 ? duration : seconds))
        player.seek(to: CMTime(seconds: target, preferredTimescale: 600))
        currentTime = target
    }

    func skip(_ delta: Double) { seek(to: currentTime + delta) }

    func setPlaybackRate(_ rate: Float) {
        playbackRate = rate
        if isPlaying { player.rate = rate }
    }

    func searchDanmaku() {
        let query = danmakuSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        danmakuSearchResults = filteredDanmaku.filter {
            (query.isEmpty || $0.text.localizedCaseInsensitiveContains(query) || $0.userName.localizedCaseInsensitiveContains(query)) &&
            (danmakuSearchSource == nil || $0.source == danmakuSearchSource)
        }
    }

    func addBlockedKeyword() {
        let value = newBlockedKeyword.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !value.isEmpty, !blockedKeywords.contains(value) else { return }
        blockedKeywords.append(value)
        newBlockedKeyword = ""
    }

    func searchSubtitles() {
        let query = subtitleSearchText.trimmingCharacters(in: .whitespacesAndNewlines)
        subtitleSearchResults = externalSubtitles.filter {
            query.isEmpty || $0.original.localizedCaseInsensitiveContains(query) ||
            ($0.translated?.localizedCaseInsensitiveContains(query) ?? false)
        }
    }

    func importSubtitle(url: URL) {
        do {
            let access = url.startAccessingSecurityScopedResource()
            defer { if access { url.stopAccessingSecurityScopedResource() } }
            let data = try Data(contentsOf: url)
            let cues = try SubtitleParser.parse(data: data, fileExtension: url.pathExtension)
            externalSubtitles = cues
            statusMessage = "已导入 \(cues.count) 条字幕"
            activeSheet = nil
        } catch {
            statusMessage = error.localizedDescription
        }
    }

    func selectSubtitleTrack(_ track: SubtitleTrack?) {
        guard let item = player.currentItem, let group = legibleGroup else { return }
        item.select(track?.nativeOption, in: group)
        selectedSubtitleTrackID = track?.id
    }

    func selectAudioTrack(_ track: AudioTrack?) {
        guard let item = player.currentItem, let group = audibleGroup else { return }
        item.select(track?.nativeOption, in: group)
        selectedAudioTrackID = track?.id
    }

    func sendAIQuestion() {
        let question = aiQuestion.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !question.isEmpty else { return }
        aiMessages.append((true, question))
        aiQuestion = ""
        aiMessages.append((false, "AI 服务尚未配置。请将影片 ID、集数、当前播放时间和字幕上下文发送到你自己的 AI 后端。"))
    }

    private func addTimeObserver() {
        timeObserver = player.addPeriodicTimeObserver(
            forInterval: CMTime(seconds: 0.2, preferredTimescale: 600),
            queue: .main
        ) { [weak self] time in
            guard let self else { return }
            Task { @MainActor in
                self.currentTime = time.seconds.isFinite ? time.seconds : 0
                let length = self.player.currentItem?.duration.seconds ?? 0
                if length.isFinite && length > 0 { self.duration = length }
            }
        }
    }

    private func loadMediaTracks() async {
        guard let item = player.currentItem, let asset = item.asset as? AVURLAsset else { return }
        do {
            let legible = try await asset.loadMediaSelectionGroup(for: .legible)
            let audible = try await asset.loadMediaSelectionGroup(for: .audible)
            legibleGroup = legible
            audibleGroup = audible

            if let legible {
                subtitleTracks = legible.options.enumerated().map { index, option in
                    SubtitleTrack(
                        id: "embedded-sub-\(index)",
                        name: option.displayName,
                        language: option.locale?.localizedString(forIdentifier: option.locale?.identifier ?? "") ?? "未知语言",
                        kind: "内封字幕",
                        isExternal: false,
                        nativeOption: option
                    )
                }
            }

            if let audible {
                audioTracks = audible.options.enumerated().map { index, option in
                    AudioTrack(
                        id: "audio-\(index)",
                        name: option.displayName,
                        language: option.locale?.localizedString(forIdentifier: option.locale?.identifier ?? "") ?? "未知语言",
                        isDefault: option == audible.defaultOption,
                        nativeOption: option
                    )
                }
            }

            await inspectMedia(asset: asset)
        } catch {
            statusMessage = "读取媒体轨道失败：\(error.localizedDescription)"
        }
    }

    private func inspectMedia(asset: AVAsset) async {
        var info = MediaInfo()
        info.hdrDisplayEligible = AVPlayer.eligibleForHDRPlayback

        do {
            let videoTracks = try await asset.loadTracks(withMediaType: .video)
            if let track = videoTracks.first {
                let size = try await track.load(.naturalSize)
                let transform = try await track.load(.preferredTransform)
                let oriented = size.applying(transform)
                info.resolution = "\(Int(abs(oriented.width))) × \(Int(abs(oriented.height)))"

                let descriptions = try await track.load(.formatDescriptions)
                if let description = descriptions.first {
                    let subtype = CMFormatDescriptionGetMediaSubType(description)
                    info.videoCodec = fourCC(subtype)
                    let extensions = (CMFormatDescriptionGetExtensions(description) as NSDictionary?) ?? [:]
                    let transfer = extensions[kCMFormatDescriptionExtension_TransferFunction] as? String ?? ""
                    let primaries = extensions[kCMFormatDescriptionExtension_ColorPrimaries] as? String ?? ""
                    if transfer.localizedCaseInsensitiveContains("2084") {
                        info.dynamicRange = "HDR10 / PQ（需结合码流确认）"
                    } else if transfer.localizedCaseInsensitiveContains("HLG") {
                        info.dynamicRange = "HLG"
                    } else if primaries.localizedCaseInsensitiveContains("2020") {
                        info.dynamicRange = "BT.2020（HDR 类型待确认）"
                    } else {
                        info.dynamicRange = "SDR 或元数据不足"
                    }
                }
            }

            let audioTracks = try await asset.loadTracks(withMediaType: .audio)
            if let track = audioTracks.first {
                let descriptions = try await track.load(.formatDescriptions)
                if let description = descriptions.first {
                    info.audioCodec = fourCC(CMFormatDescriptionGetMediaSubType(description))
                    info.audioChannels = "音轨信息已读取"
                }
            }
        } catch {
            info.notes.append("媒体元数据读取不完整：\(error.localizedDescription)")
        }

        if !info.hdrDisplayEligible {
            info.notes.append("当前设备或显示链路未报告 HDR 显示资格。")
        } else {
            info.notes.append("设备具备 HDR 显示资格；不代表当前片源一定是 HDR。")
        }
        info.notes.append("Dolby Vision / Dolby Atmos 需结合实际编码、封装、系统和输出设备验证，不能仅凭设备能力推断。")
        mediaInfo = info
    }

    private func fourCC(_ code: FourCharCode) -> String {
        let chars = [
            Character(UnicodeScalar((code >> 24) & 0xff)!),
            Character(UnicodeScalar((code >> 16) & 0xff)!),
            Character(UnicodeScalar((code >> 8) & 0xff)!),
            Character(UnicodeScalar(code & 0xff)!)
        ]
        return String(chars).trimmingCharacters(in: .whitespacesAndNewlines)
    }
}
