import SwiftUI

/// 1.23.182 删除源文件（网盘上也删）：文件源长按、子文件夹右上角 ⋯、搜索结果长按共用
@MainActor
enum SourceDelete {
    static func run(_ source: MediaSource, _ f: RemoteFile) async -> String {
        do {
            try await SourceStore.shared.provider(for: source).deleteRemote(f)
            LibraryStore.shared.forgetRemote(source: source.id, file: f)
            ReadingStore.shared.forgetRemote(source: source.id, file: f)   // 1.23.189 阅读库同步
            return "已删除「\(f.name)」"
        } catch {
            return "没有删除：\(error.localizedDescription)"
        }
    }
    static func title(_ f: RemoteFile) -> String { "删除「\(f.name)」？" }
    static let message = "会从网盘上删除这个文件或文件夹（含里面的全部内容），无法撤销。媒体库里对应的影片、阅读库里对应的漫画和电子书也会移除。"
}
