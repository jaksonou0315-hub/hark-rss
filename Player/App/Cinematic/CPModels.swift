import Foundation

// MARK: - 1.23.255 CinematicPlayer Phase3 界面：模型
// 原 Phase3 PlayerModels.swift 的类型加 CP 前缀；示例剧集（DemoEpisodeData / 测试 HLS）已删除，剧集来自 Hark 媒体库 / 同目录视频。

struct CPEpisode: Identifiable, Hashable {
    let id: String
    let season: String
    let number: Int
    let title: String
    let thumbnailURL: URL?
    var backdropURL: URL? = nil
    var posterURL: URL? = nil
    var watchedProgress: Double
    var isWatched: Bool
    var isCurrent: Bool = false

    var displayNumber: String { "第 \(number) 集" }

    static func == (a: CPEpisode, b: CPEpisode) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

struct CPMediaTrackOption: Identifiable, Hashable {
    let id: Int
    let title: String
    let language: String
}

enum CPPlayerPanel: String, Identifiable {
    case episodes, source, subtitles, audio, danmaku, display, ai, more
    /// Hark 自有功能放进的 Phase3 风格窄面板（字幕轨道 / 翻译 / 样式；弹幕显示设置）
    case subtitleSettings, danmakuSettings
    var id: String { rawValue }

    /// Phase3 的三个横屏大面板工作区
    var isWorkspace: Bool { self == .danmaku || self == .subtitles || self == .ai }
}

enum CPSheet: String, Identifiable {
    case subtitleStyle, aiTranslateSettings
    var id: String { rawValue }
}
