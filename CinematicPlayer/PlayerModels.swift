import SwiftUI
import AVFoundation

enum DanmakuStyle: String, CaseIterable, Identifiable {
    case cinematic = "影院模式"
    case classic = "经典模式"
    var id: String { rawValue }
}

enum DanmakuSource: String, CaseIterable, Identifiable {
    case community = "自建社区"
    case external = "外部弹幕"
    var id: String { rawValue }
}

enum SubtitleDisplayMode: String, CaseIterable, Identifiable {
    case original = "原字幕"
    case translated = "翻译字幕"
    case bilingual = "双语字幕"
    var id: String { rawValue }
}

enum SubtitleTranslationMode: String, CaseIterable, Identifiable {
    case off = "关闭翻译"
    case local = "本地翻译"
    case ai = "AI 翻译"
    var id: String { rawValue }
}

enum PlayerSheet: String, Identifiable {
    case danmaku, danmakuSearch, subtitles, subtitleSearch
    case audio, videoInfo, episodes, display
    var id: String { rawValue }
}

struct DanmakuMessage: Identifiable, Hashable {
    let id: String
    let text: String
    let time: Double
    let source: DanmakuSource
    let userName: String
    let likes: Int
    let colorHex: String

    var color: Color {
        Color(hex: colorHex) ?? .white
    }
}

struct SubtitleCue: Identifiable, Hashable {
    let id: Int
    let start: Double
    let end: Double
    let original: String
    var translated: String?
}

struct SubtitleTrack: Identifiable, Hashable {
    let id: String
    let name: String
    let language: String
    let kind: String
    let isExternal: Bool
    var nativeOption: AVMediaSelectionOption? = nil

    static func == (lhs: SubtitleTrack, rhs: SubtitleTrack) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct AudioTrack: Identifiable, Hashable {
    let id: String
    let name: String
    let language: String
    let isDefault: Bool
    var nativeOption: AVMediaSelectionOption? = nil

    static func == (lhs: AudioTrack, rhs: AudioTrack) -> Bool {
        lhs.id == rhs.id
    }

    func hash(into hasher: inout Hasher) { hasher.combine(id) }
}

struct MediaInfo {
    var videoCodec = "检测中"
    var resolution = "检测中"
    var frameRate = "—"
    var dynamicRange = "未知"
    var audioCodec = "检测中"
    var audioChannels = "—"
    var hdrDisplayEligible = AVPlayer.eligibleForHDRPlayback
    var notes: [String] = []
}

extension Color {
    init?(hex: String) {
        let value = hex.trimmingCharacters(in: CharacterSet.alphanumerics.inverted)
        guard let number = UInt64(value, radix: 16) else { return nil }
        let r, g, b: UInt64
        if value.count == 6 {
            (r, g, b) = ((number >> 16) & 0xff, (number >> 8) & 0xff, number & 0xff)
        } else {
            return nil
        }
        self.init(
            .sRGB,
            red: Double(r) / 255,
            green: Double(g) / 255,
            blue: Double(b) / 255,
            opacity: 1
        )
    }
}
