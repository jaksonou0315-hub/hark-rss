import SwiftUI
import UniformTypeIdentifiers

// MARK: - 1.23.218 从「文件」App 导入书籍：复制到 Application Support/Reading/Imported，离线可读
// 导入的书用固定的 sourceId（不是文件源），ReadingFiles 直接读本地副本；合并 / ComicInfo / 封面 / 匹配和扫描入库的同一套。

enum ReadImported {
    static let sid = UUID(uuidString: "00000000-0000-0000-0000-0000000F11E5")!
    static var dir: URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Reading/Imported", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static let types: [UTType] = ["cbz", "cbr", "zip", "rar", "epub", "pdf"].compactMap { UTType(filenameExtension: $0) }

    /// 导入一批文件；pdf 按当前页（漫画 / 电子书）归类
    @MainActor static func run(_ urls: [URL], pdfKind: ReadKind) {
        for u in urls { importOne(u, pdfKind: pdfKind) }
    }

    @MainActor private static func importOne(_ src: URL, pdfKind: ReadKind) {
        let ext = src.pathExtension.lowercased()
        let kind: ReadKind = ["cbz", "cbr", "zip", "rar"].contains(ext) ? .comic : (ext == "epub" ? .ebook : pdfKind)
        let fmt: ReadFormat = ["cbz", "zip"].contains(ext) ? .zip : (["cbr", "rar"].contains(ext) ? .rar : (ext == "epub" ? .epub : .pdf))
        let ok = src.startAccessingSecurityScopedResource()
        let size = ((try? src.resourceValues(forKeys: [.fileSizeKey]))?.fileSize).map(Int64.init) ?? 0
        let name = src.lastPathComponent
        let bid = "i|" + kind.rawValueString + "|" + ReadExt.hash(name + "|\(size)")
        let imp = ReadImport.shared
        // 同名同大小导入过：跳过
        if ReadingStore.shared.book(bid) != nil || ReadingStore.shared.books.contains(where: { $0.id == bid }) {
            if ok { src.stopAccessingSecurityScopedResource() }
            imp.track(bid, name: name, kind: kind, stage: .completed)
            return
        }
        imp.track(bid, name: name, kind: kind, stage: .copying)
        let stored = ReadExt.hash(bid) + "." + (ext.isEmpty ? "bin" : ext)
        let dst = dir.appendingPathComponent(stored)
        Task {
            let err: String? = await Task.detached(priority: .utility) { () -> String? in
                defer { if ok { src.stopAccessingSecurityScopedResource() } }
                let fm = FileManager.default
                try? fm.removeItem(at: dst)
                var coordErr: NSError?
                var copyErr: Error?
                NSFileCoordinator().coordinate(readingItemAt: src, options: .withoutChanges, error: &coordErr) { u in
                    do { try fm.copyItem(at: u, to: dst) } catch { copyErr = error }
                }
                if let e = copyErr ?? coordErr { return "复制失败：\(e.localizedDescription)" }
                return nil
            }.value
            if let err { imp.track(bid, name: name, kind: kind, stage: .failed, error: err); return }
            imp.track(bid, name: name, kind: kind, stage: .parsing)
            let realSize = ((try? dst.resourceValues(forKeys: [.fileSizeKey]))?.fileSize).map(Int64.init) ?? size
            let file = RemoteFile(id: stored, name: name, path: stored, isDir: false, size: realSize)
            let base = (name as NSString).deletingPathExtension
            let b = ReadBook(id: bid, kind: kind, title: base, sourceId: sid, folderId: "imported|" + kind.rawValueString,
                             chapters: [ReadChapter(title: base, file: file, format: fmt)], added: Date())
            ReadingStore.shared.addImported(b)
            if kind == .comic {
                imp.track(bid, name: name, kind: kind, stage: .searchingMetadata)
                ReadingMeta.shared.autoFill([b])
                if let st = ReadingMeta.shared.meta(bid)?.state, st != .none { imp.track(bid, name: name, kind: kind, stage: .completed) }
            } else {
                imp.track(bid, name: name, kind: kind, stage: .completed)
            }
        }
    }

    /// 删除本机副本（书从阅读库移除时）
    static func deleteFiles(_ b: ReadBook) {
        for c in b.chapters where (c.sid ?? b.sourceId) == sid {
            let u = dir.appendingPathComponent(c.file.path)
            try? FileManager.default.removeItem(at: u)
            try? FileManager.default.removeItem(at: dir.appendingPathComponent("epub-" + u.deletingPathExtension().lastPathComponent, isDirectory: true))
        }
    }
}

extension ReadKind { var rawValueString: String { self == .comic ? "comic" : "ebook" } }

extension Notification.Name {
    /// 「添加到阅读」→ 添加文件夹来源：切到 文件源 并打开添加来源
    static let readingAddSource = Notification.Name("reading.addSource")
}

/// 「添加到阅读」
struct ReadingAddSheet: View {
    let kind: ReadKind
    @Environment(\.dismiss) private var dismiss
    @State private var picking = false

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            Text("添加到阅读").font(.title2.bold()).padding(.top, 8)
            Button {
                dismiss()
                ReadAfter.run(0.35) { NotificationCenter.default.post(name: .readingAddSource, object: nil) }
            } label: {
                row(icon: "line.3.horizontal", tint: Color.white.opacity(0.18), title: "添加文件夹来源", sub: "SMB / WebDAV / 网盘，持续扫描")
            }
            .buttonStyle(.plain)
            Button { picking = true } label: {
                row(icon: "plus", tint: .blue, title: "从「文件」导入书籍", sub: "CBZ / CBR / EPUB / PDF，可多选")
            }
            .buttonStyle(.plain)
            Text("选好后进「扫描详情」：排队 → 读取中 → 补全资料 → 完成\n导入的文件复制到本机，离线可读")
                .font(.footnote).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(20)
        .presentationDetents([.fraction(1/3), .large])
        .presentationBackground { ReadImportSheetGlassBackground() }
        .fileImporter(isPresented: $picking, allowedContentTypes: ReadImported.types, allowsMultipleSelection: true) { r in
            if case .success(let urls) = r, !urls.isEmpty {
                ReadImported.run(urls, pdfKind: kind)
                dismiss()
            }
        }
    }

    private func row(icon: String, tint: Color, title: String, sub: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.title3.weight(.semibold)).foregroundStyle(.white)
                .frame(width: 48, height: 48).background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tint))
            VStack(alignment: .leading, spacing: 3) {
                Text(title).font(.headline)
                Text(sub).font(.footnote).foregroundStyle(.secondary)
            }
            Spacer()
        }
        .padding(14)
        .contentShape(Rectangle())
        .glass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
    }
}

/// 导入 sheet 背景真清玻璃：iOS 26 Glass.clear 系统底色染色（玻璃在内容之下，深浅自适应），旧系统回退 regularMaterial
struct ReadImportSheetGlassBackground: View {
    var body: some View {
        if #available(iOS 26.0, *) {
            Color.clear.glassEffect(Glass.clear.tint(Color(.systemBackground).opacity(0.35)), in: Rectangle()).ignoresSafeArea()
        } else {
            Rectangle().fill(.regularMaterial).ignoresSafeArea()
        }
    }
}
