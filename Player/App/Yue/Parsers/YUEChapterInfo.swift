// 来自「书斋」，合并进「阅」（2026-12-13）
import Foundation

/// 章节目录项。不同格式使用不同字段：
/// - TXT：start / length（content.txt 全文的 UTF-16 偏移与长度）
/// - EPUB：href（相对书目录的 XHTML 路径，可含 #fragment），level 为目录层级
/// - PDF：pageIndex（0 起）
struct YUEChapterInfo: Codable, Hashable, Sendable, Identifiable {
    var id: Int { index }
    var index: Int
    var title: String
    var start: Int
    var length: Int
    var href: String?
    var pageIndex: Int?
    var level: Int

    init(index: Int, title: String, start: Int = 0, length: Int = 0,
         href: String? = nil, pageIndex: Int? = nil, level: Int = 0) {
        self.index = index
        self.title = title
        self.start = start
        self.length = length
        self.href = href
        self.pageIndex = pageIndex
        self.level = level
    }

    /// TXT 章节的 NSRange
    var range: NSRange { NSRange(location: start, length: length) }

    /// href 去掉 #fragment 后的文件路径
    var hrefPath: String? {
        guard let href else { return nil }
        return href.components(separatedBy: "#").first
    }
}
