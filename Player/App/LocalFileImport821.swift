import SwiftUI
import UniformTypeIdentifiers

// 821 添加本地文件：文件选择多选，电子书走统一导入，其余复制进本机文件（Documents）并重扫各库
// 828 修「选定点打开没反应」：原回调在主线程同步复制（截图 25MB 级音频），选择器收起动画被堵死、
// 看起来点打开毫无反应；且完成即设 message 弹 alert，与未收完的选择器（AddSourceSheet 本身还是 sheet）
// 呈现冲突，提示被吞。改：回调只收 URL，等选择器收完（0.45s）再导入，复制移后台，
// 结果弹窗在导入完成后设；失败/空选也给提示，不再 try? 静默吞。
@MainActor
enum LocalFileImport821 {
    static func handleAsync828(_ urls: [URL]) async -> String {
        let books = urls.filter { YUELibrary.isSupported($0) }
        let rest = urls.filter { !YUELibrary.isSupported($0) }
        if !books.isEmpty { YUEBridge.library.importBooks(books) }
        // 复制移后台：安全作用域在复制期间逐个开/关（原 defer 在循环里要等函数结束才关）
        let (copied, failed): (Int, Int) = await Task.detached(priority: .userInitiated) { () -> (Int, Int) in
            var copied = 0, failed = 0
            let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            for url in rest {
                let scoped = url.startAccessingSecurityScopedResource()
                var dest = root.appendingPathComponent(url.lastPathComponent)
                if FileManager.default.fileExists(atPath: dest.path) {
                    let stem = url.deletingPathExtension().lastPathComponent
                    let ext = url.pathExtension
                    var n = 2
                    while FileManager.default.fileExists(atPath: dest.path) {
                        dest = root.appendingPathComponent(ext.isEmpty ? "\(stem) \(n)" : "\(stem) \(n).\(ext)")
                        n += 1
                    }
                }
                do { try FileManager.default.copyItem(at: url, to: dest); copied += 1 }
                catch { failed += 1 }
                if scoped { url.stopAccessingSecurityScopedResource() }
            }
            return (copied, failed)
        }.value
        if copied > 0 { rescan821() }
        var parts: [String] = []
        if !books.isEmpty { parts.append("\(books.count) 本电子书导入中") }
        if copied > 0 { parts.append("已添加 \(copied) 个本地文件") }
        if failed > 0 { parts.append("\(failed) 个失败") }
        return parts.isEmpty ? "没有添加文件" : parts.joined(separator: "，")
    }

    private static func rescan821() {
        MYZBridge.library.scanDocuments()
        ReadingStore.shared.rescanAll()
        Task { await MusicStore.shared.rescanAll() }
        if let local = SourceStore.shared.sources.first(where: { $0.kind == .local }) {
            let favs = FolderFavorites.shared.items.filter { $0.sourceId == local.id }
            Task { for f in favs { await LibraryStore.shared.rescanDir(source: local, dir: f.dir, newOnly: true) } }
        }
    }
}

struct LocalFileImportModifier821: ViewModifier {
    @Binding var picking: Bool
    @Binding var message: String?
    func body(content: Content) -> some View {
        content.fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { r in
            switch r {
            case .success(let urls):
                guard !urls.isEmpty else { return }
                Task { @MainActor in
                    // 等选择器收完再导入+弹窗，避免呈现冲突吞提示、主线程堵收起动画
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    message = await LocalFileImport821.handleAsync828(urls)
                }
            case .failure(let error):
                if (error as? CocoaError)?.code == .userCancelled { return }
                Task { @MainActor in
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    message = "添加失败：\(error.localizedDescription)"
                }
            }
        }
    }
}

extension View {
    func localFileImport821(picking: Binding<Bool>, message: Binding<String?>) -> some View {
        modifier(LocalFileImportModifier821(picking: picking, message: message))
    }
}
