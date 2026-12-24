import SwiftUI
import UniformTypeIdentifiers

// 821 添加本地文件：文件选择多选，电子书走统一导入，其余复制进本机文件（Documents）并重扫各库
@MainActor
enum LocalFileImport821 {
    static func handle(_ urls: [URL]) -> String {
        let books = urls.filter { YUELibrary.isSupported($0) }
        let rest = urls.filter { !YUELibrary.isSupported($0) }
        if !books.isEmpty { YUEBridge.library.importBooks(books) }
        var copied = 0, failed = 0
        let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        for url in rest {
            let scoped = url.startAccessingSecurityScopedResource()
            defer { if scoped { url.stopAccessingSecurityScopedResource() } }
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
        }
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
            if let urls = try? r.get(), !urls.isEmpty { message = LocalFileImport821.handle(urls) }
        }
    }
}

extension View {
    func localFileImport821(picking: Binding<Bool>, message: Binding<String?>) -> some View {
        modifier(LocalFileImportModifier821(picking: picking, message: message))
    }
}

// 821 rerun marker
