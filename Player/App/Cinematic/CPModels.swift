import Foundation
import CoreGraphics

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

/// 917 抽屉面板只剩两件：字幕搜索中心 / 画面设置；1010 播放信息已删，
/// 1016 三点更多面板整删（内容逐项迁右上顶栏/左中/右中后只剩跳过片头片尾，
/// 同迁右上），抽屉只剩这两件。
/// 弹幕/倍速/字幕/AI字幕/音频改 ATV 玻璃菜单（ATVMenu917），选集改标签页。
enum CPPlayerPanel: String, Identifiable {
    case subtitles, display
    var id: String { rawValue }
}

/// 917 ATV 五个玻璃弹出菜单；1012 定时关闭移右上顶栏，档位菜单同体系
/// 锚定时钮下方展开（其余五菜单锚右下钮上方）；1016 跳过片头片尾同迁
/// 右上，菜单锚跳过钮下方展开
enum ATVMenu917: String, Hashable {
    case danmaku, speed, subtitles, aiSubtitles, audio, sleep, skip1016
}

// MARK: - 840 播放页状态（1016 原 VideoMorePanel.swift 状态类型迁入本文件，
// 面板整删后状态仍由 CPPlayerViewModel.moreState840 持有单一真相：
// 跳过片头片尾（右上菜单）/ 画面比例（画面设置子页）/ 定时关闭（右上菜单））
struct VideoMoreState: Equatable {
    var introEnd: Double? = nil          // 秒
    var outroStart: Double? = nil
    var autoSkip = true
    var aspect: VideoAspect = .original
    var sleepTimer: VideoSleepTimer840 = .off
}

enum VideoAspect: String, CaseIterable, Identifiable {
    case original = "原始", fill = "填充", r169 = "16:9", r43 = "4:3"
    var id: String { rawValue }
    /// 强制比例（原始/填充走现有 fillMode，不强制）
    var forcedRatio840: CGFloat? {
        switch self {
        case .r169: return 16.0 / 9.0
        case .r43: return 4.0 / 3.0
        case .original, .fill: return nil
        }
    }
}

enum VideoSleepTimer840: Equatable {
    case off, minutes(Int), endOfEpisode
    var label: String {
        switch self {
        case .off: "定时关闭"
        case .minutes(let m): "\(m) 分钟"
        case .endOfEpisode: "播完本集"
        }
    }
}

enum CPSheet: String, Identifiable {
    case subtitleStyle, aiTranslateSettings
    var id: String { rawValue }
}
