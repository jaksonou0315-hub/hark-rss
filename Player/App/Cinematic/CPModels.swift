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
    var seasonNumber899: Int = 1
    var duration899: TimeInterval? = nil
    var synopsis899: String = ""
    var resumeKey904: String? = nil   // 904 选集进度现读 Resume，不用进页快照

    var displayNumber: String { "第 \(number) 集" }

    static func == (a: CPEpisode, b: CPEpisode) -> Bool { a.id == b.id }
    func hash(into h: inout Hasher) { h.combine(id) }
}

struct CPMediaTrackOption: Identifiable, Hashable {
    let id: Int
    let title: String
    let language: String
}

/// 917 抽屉面板只剩三件：播放信息 / 字幕搜索中心 / 画面设置（更多面板子页）。
/// 弹幕/倍速/字幕/AI字幕/音频改 ATV 玻璃菜单（ATVMenu917），选集改标签页。
enum CPPlayerPanel: String, Identifiable {
    case source, subtitles, display, more
    var id: String { rawValue }
}

/// 917 ATV 五个玻璃弹出菜单
enum ATVMenu917: String, Hashable {
    case danmaku, speed, subtitles, aiSubtitles, audio
}

enum CPSheet: String, Identifiable {
    case subtitleStyle, aiTranslateSettings
    var id: String { rawValue }
}
