// 来自「书斋」，合并进「阅」（2026-12-13）
import Foundation

/// 简繁转换模式
enum YUEConversionMode: String, CaseIterable, Codable, Identifiable, Sendable {
    case none, toSimplified, toTraditional

    var id: String { rawValue }

    var displayName: String {
        switch self {
        case .none: return "原文"
        case .toSimplified: return "转简体"
        case .toTraditional: return "转繁体"
        }
    }
}

/// 基于 ICU 变换（StringTransform "Hant-Hans" / "Hans-Hant"）的简繁转换。
///
/// 注意：ICU 转换以字为主，但个别字符可能改变 UTF-16 长度（例如扩展区字符），
/// 而阅读器的偏移（进度、高亮）依赖等长。`convertPreservingLength` 在整体长度变化时
/// 退回逐字转换：每个字符单独转换，若该字符转换后 UTF-16 长度不同则保留原字。
/// 逐字转换不处理词组（如“头发/頭髮”之外的一对多词汇），仅保证等长，不保证用词完全准确。
enum YUEChineseConverter {
    private static let toHans = StringTransform("Hant-Hans")
    private static let toHant = StringTransform("Hans-Hant")

    /// 直接转换，可能改变长度（适合标题、搜索关键词）
    static func convert(_ text: String, mode: YUEConversionMode) -> String {
        guard let transform = transform(for: mode), !text.isEmpty else { return text }
        return text.applyingTransform(transform, reverse: false) ?? text
    }

    /// 保证 UTF-16 长度不变的转换（适合正文显示，偏移可直接复用）
    static func convertPreservingLength(_ text: String, mode: YUEConversionMode) -> String {
        guard let transform = transform(for: mode), !text.isEmpty else { return text }
        if let whole = text.applyingTransform(transform, reverse: false),
           whole.utf16.count == text.utf16.count {
            return whole
        }
        // 退回逐字转换
        var out = String()
        out.reserveCapacity(text.count)
        for ch in text {
            let s = String(ch)
            if let t = s.applyingTransform(transform, reverse: false), t.utf16.count == s.utf16.count {
                out += t
            } else {
                out += s
            }
        }
        return out
    }

    private static func transform(for mode: YUEConversionMode) -> StringTransform? {
        switch mode {
        case .none: return nil
        case .toSimplified: return toHans
        case .toTraditional: return toHant
        }
    }
}
