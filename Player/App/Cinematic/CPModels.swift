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

enum CPPlayerPanel: String, Identifiable {
    case episodes, source, subtitles, audio, display, more
    /// Hark 自有功能放进的 Phase3 风格窄面板（字幕轨道 / 翻译 / 样式；弹幕显示设置）
    case subtitleSettings, danmakuSettings
    /// 1.23.261 倍速竖列表（锚定在底栏倍速按钮上）
    case speed
    var id: String { rawValue }


    /// 1.23.261 面板只有两种容器：底部升起抽屉 / 锚定在触发按钮旁的紧凑菜单
    var style: CPPanelStyle {
        switch self {
        case .subtitleSettings, .danmakuSettings, .speed, .more: return .menu
        default: return .drawer
        }
    }
}

enum CPPanelStyle {
    /// 固定高度（横屏 45% / 竖屏 50%）、左右 16、顶部圆角 22，从底边升起
    case drawer
    /// 固定宽 280（倍速 150）、行高 56、最大高 300 可滚动，从触发按钮位置弹出
    case menu
}

enum CPSheet: String, Identifiable {
    case subtitleStyle, aiTranslateSettings
    var id: String { rawValue }
}
