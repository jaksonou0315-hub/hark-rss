import SwiftUI
import UniformTypeIdentifiers

// 821 添加本地文件：文件选择多选，电子书走统一导入，其余复制进本机文件（Documents）并重扫各库
// 828 修「选定点打开没反应」：原回调在主线程同步复制（截图 25MB 级音频），选择器收起动画被堵死、
// 看起来点打开毫无反应；且完成即设 message 弹 alert，与未收完的选择器（AddSourceSheet 本身还是 sheet）
// 呈现冲突，提示被吞。改：回调只收 URL，等选择器收完（0.45s）再导入，复制移后台，
// 结果弹窗在导入完成后设；失败/空选也给提示，不再 try? 静默吞。
/// 859 添加来源弹窗意图：弹窗内只记意图并关闭自己，fileImporter 只挂外层文件源页一处，
/// sheet onDismiss 后等 0.35s 再打开选择器，避免弹窗里挂选择器的呈现冲突。
enum AddSourceAction859 { case localFiles }

@MainActor
enum LocalFileImport821 {
    static func handleAsync828(_ urls: [URL]) async -> String {
        // 875 H22 同批重复选择去重（同 URL 只导入一次）
        var seen875 = Set<String>()
        let unique875 = urls.filter { seen875.insert($0.absoluteString).inserted }
        let books = unique875.filter { YUELibrary.isSupported($0) }
        let rest = unique875.filter { !YUELibrary.isSupported($0) }
        if !books.isEmpty { YUEBridge.library.importBooks(books) }
        // 复制移后台：安全作用域在复制期间逐个开/关（原 defer 在循环里要等函数结束才关）
        let (copied, failed, skipped875): (Int, Int, Int) = await Task.detached(priority: .userInitiated) { () -> (Int, Int, Int) in
            var copied = 0, failed = 0, skipped = 0
            let root = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
            for url in rest {
                let scoped = url.startAccessingSecurityScopedResource()
                var dest = root.appendingPathComponent(url.lastPathComponent)
                // 875 H22 重复导入：同名同大小已存在跳过，不再生成「名字 2」副本
                if FileManager.default.fileExists(atPath: dest.path) {
                    let srcSize = (try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
                    let dstSize = (try? dest.resourceValues(forKeys: [.fileSizeKey]))?.fileSize
                    if let srcSize, let dstSize, srcSize == dstSize {
                        skipped += 1
                        if scoped { url.stopAccessingSecurityScopedResource() }
                        continue
                    }
                }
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
            return (copied, failed, skipped)
        }.value
        if copied > 0 { rescan821() }
        var parts: [String] = []
        if !books.isEmpty { parts.append("\(books.count) 本电子书导入中") }
        if copied > 0 { parts.append("已添加 \(copied) 个本地文件") }
        if skipped875 > 0 { parts.append("\(skipped875) 个已存在，跳过") }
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

/// 875 H22 导入结果全局中心：结果弹窗不再挂在可能已 pop 的页面上，
/// 也不与 sheet 呈现冲突被吞。多个入口（文件源根/添加文件源页）各自
/// 注册 presenter，只有当前最上层入口呈现；上层 pop 后自动落回根入口。
@MainActor
final class LocalImportCenter875: ObservableObject {
    static let shared = LocalImportCenter875()
    @Published var message: String? = nil
    @Published var importing = false
    private var presenters875: [UUID] = []
    var topPresenter875: UUID? { presenters875.last }
    func register875(_ id: UUID) {
        if !presenters875.contains(id) { presenters875.append(id) }
    }
    func unregister875(_ id: UUID) { presenters875.removeAll { $0 == id } }
    private init() {}
}

struct LocalFileImportModifier821: ViewModifier {
    @Binding var picking: Bool
    @Binding var message: String?
    @Binding var importing859: Bool   // 859 导入中进度（后台复制期间显示）
    @ObservedObject private var center875 = LocalImportCenter875.shared
    @State private var presenterID875 = UUID()
    func body(content: Content) -> some View {
        content
            .fileImporter(isPresented: $picking, allowedContentTypes: [.item], allowsMultipleSelection: true) { r in
                switch r {
                case .success(let urls):
                    guard !urls.isEmpty else { return }
                    // 875 H22 导入进行中重复触发直接忽略，不并发重复导入
                    guard !center875.importing else { return }
                    center875.importing = true
                    importing859 = true
                    Task { @MainActor in
                        // 等选择器收完再导入+弹窗，避免呈现冲突吞提示、主线程堵收起动画
                        try? await Task.sleep(nanoseconds: 450_000_000)
                        center875.message = await LocalFileImport821.handleAsync828(urls)
                        center875.importing = false
                        importing859 = false
                    }
                case .failure(let error):
                    if (error as? CocoaError)?.code == .userCancelled { return }
                    Task { @MainActor in
                        try? await Task.sleep(nanoseconds: 450_000_000)
                        center875.message = "添加失败：\(error.localizedDescription)"
                    }
                }
            }
            .overlay {
                if importing859 || center875.importing {
                    // 875 H22 浮层阻断操作：全屏遮罩吞点按，导入中不能再点添加/切页触发重复
                    ZStack {
                        Color.black.opacity(0.25).ignoresSafeArea()
                        ProgressView("正在导入…")
                            .padding(.horizontal, 20).padding(.vertical, 16)
                            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                            .environment(\.colorScheme, .light)
                            .dynamicTypeSize(.large)   // 字号锁定
                    }
                    .contentShape(Rectangle())
                    .onTapGesture {}
                }
            }
            .alert("添加本地文件", isPresented: Binding(
                get: { center875.message != nil && center875.topPresenter875 == presenterID875 },
                set: { if !$0 { center875.message = nil; message = nil } })) {
                Button("好") { center875.message = nil; message = nil }
            } message: { Text(center875.message ?? "") }
            .onAppear { center875.register875(presenterID875) }
            .onDisappear { center875.unregister875(presenterID875) }
    }
}

extension View {
    func localFileImport821(picking: Binding<Bool>, message: Binding<String?>, importing: Binding<Bool>) -> some View {
        modifier(LocalFileImportModifier821(picking: picking, message: message, importing859: importing))
    }
}
