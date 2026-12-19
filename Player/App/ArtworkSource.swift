import Foundation

/// 所有背景图片来源。cacheKey 必须稳定，图片内容变化时应更新 revision。
public enum ArtworkSource: Sendable {
    case remote(URL, revision: String = "")
    case localFile(URL, revision: String = "")
    case asset(String, revision: String = "")

    public var cacheKey: String {
        switch self {
        case let .remote(url, revision): return "remote|\(url.absoluteString)|\(revision)"
        case let .localFile(url, revision): return "file|\(url.standardizedFileURL.path)|\(revision)"
        case let .asset(name, revision): return "asset|\(name)|\(revision)"
        }
    }
}
