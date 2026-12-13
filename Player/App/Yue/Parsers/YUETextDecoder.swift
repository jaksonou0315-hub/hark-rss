// 来自「书斋」，合并进「阅」（2026-12-13）
import Foundation

/// 文本编码探测与解码：BOM → 严格 UTF-8 → GB18030 → GBK → Big5 → 有损 UTF-8
enum YUETextDecoder {
    static let gb18030: String.Encoding = {
        let cf = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GB_18030_2000.rawValue))
        return String.Encoding(rawValue: cf)
    }()

    static let gbk: String.Encoding = {
        let cf = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.GBK_95.rawValue))
        return String.Encoding(rawValue: cf)
    }()

    static let big5: String.Encoding = {
        let cf = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5_HKSCS_1999.rawValue))
        return String.Encoding(rawValue: cf)
    }()

    static let big5Plain: String.Encoding = {
        let cf = CFStringConvertEncodingToNSStringEncoding(CFStringEncoding(CFStringEncodings.big5.rawValue))
        return String.Encoding(rawValue: cf)
    }()

    /// 解码结果与识别出的编码名
    static func decode(_ data: Data) -> (text: String, encodingName: String) {
        if data.isEmpty { return ("", "UTF-8") }
        let bytes = [UInt8](data.prefix(4))

        // BOM
        if bytes.count >= 3, bytes[0] == 0xEF, bytes[1] == 0xBB, bytes[2] == 0xBF {
            return (String(decoding: data.dropFirst(3), as: UTF8.self), "UTF-8 BOM")
        }
        if bytes.count >= 2, bytes[0] == 0xFF, bytes[1] == 0xFE,
           let s = String(data: data, encoding: .utf16LittleEndian) {
            return (s.hasPrefix("\u{FEFF}") ? String(s.dropFirst()) : s, "UTF-16LE")
        }
        if bytes.count >= 2, bytes[0] == 0xFE, bytes[1] == 0xFF,
           let s = String(data: data, encoding: .utf16BigEndian) {
            return (s.hasPrefix("\u{FEFF}") ? String(s.dropFirst()) : s, "UTF-16BE")
        }

        // 严格 UTF-8（String(data:encoding:) 遇非法序列返回 nil）
        if let s = String(data: data, encoding: .utf8) { return (s, "UTF-8") }

        for (enc, name) in [(gb18030, "GB18030"), (gbk, "GBK"), (big5, "Big5-HKSCS"), (big5Plain, "Big5")] {
            if let s = String(data: data, encoding: enc) { return (s, name) }
        }

        // 有损兜底
        return (String(decoding: data, as: UTF8.self), "UTF-8(有损)")
    }

    static func decodeFile(_ url: URL) throws -> (text: String, encodingName: String) {
        let data = try Data(contentsOf: url, options: .mappedIfSafe)
        return decode(data)
    }
}
