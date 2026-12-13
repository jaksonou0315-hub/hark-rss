import Foundation

enum SubtitleParserError: Error, LocalizedError {
    case unsupportedFormat
    case invalidContent

    var errorDescription: String? {
        switch self {
        case .unsupportedFormat: "目前支持 SRT 和 WebVTT 字幕。"
        case .invalidContent: "字幕文件无法解析或内容为空。"
        }
    }
}

enum SubtitleParser {
    static func parse(data: Data, fileExtension: String) throws -> [SubtitleCue] {
        guard let text = String(data: data, encoding: .utf8)
                ?? String(data: data, encoding: .utf16) else {
            throw SubtitleParserError.invalidContent
        }
        let ext = fileExtension.lowercased()
        switch ext {
        case "srt": return parseSRT(text)
        case "vtt", "webvtt": return parseVTT(text)
        default: throw SubtitleParserError.unsupportedFormat
        }
    }

    private static func parseSRT(_ text: String) -> [SubtitleCue] {
        let normalized = text.replacingOccurrences(of: "\r\n", with: "\n")
        let blocks = normalized.components(separatedBy: "\n\n")
        var result: [SubtitleCue] = []

        for block in blocks {
            let lines = block.components(separatedBy: "\n")
                .filter { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
            guard lines.count >= 2 else { continue }
            guard let timingIndex = lines.firstIndex(where: { $0.contains("-->") }) else { continue }
            let timing = lines[timingIndex].components(separatedBy: "-->")
            guard timing.count == 2,
                  let start = parseTimestamp(timing[0]),
                  let end = parseTimestamp(timing[1]) else { continue }
            let body = lines.dropFirst(timingIndex + 1)
                .joined(separator: "\n")
                .replacingOccurrences(of: "<[^>]+>", with: "", options: .regularExpression)
            guard !body.isEmpty else { continue }
            result.append(SubtitleCue(id: result.count, start: start, end: end, original: body, translated: nil))
        }
        return result
    }

    private static func parseVTT(_ text: String) -> [SubtitleCue] {
        let normalized = text
            .replacingOccurrences(of: "\r\n", with: "\n")
            .replacingOccurrences(of: "WEBVTT", with: "")
        return parseSRT(normalized)
    }

    private static func parseTimestamp(_ raw: String) -> Double? {
        let value = raw.trimmingCharacters(in: .whitespaces)
            .replacingOccurrences(of: ",", with: ".")
        let parts = value.components(separatedBy: ":")
        guard parts.count == 3,
              let hours = Double(parts[0]),
              let minutes = Double(parts[1]),
              let seconds = Double(parts[2]) else { return nil }
        return hours * 3600 + minutes * 60 + seconds
    }
}
