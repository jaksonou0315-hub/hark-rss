import SwiftUI
import UniformTypeIdentifiers
import PDFKit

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

    /// 881 正在导入的 bid，防并发重复导入同一文件
    @MainActor private static var inFlight881: Set<String> = []

    /// 881 导入前内容校验（后台调用）：zip/cbz/rar/cbr 里没图不算漫画成功，
    /// epub 缺 OPF、pdf 打不开/零页、空文件都明说失败。返回 nil = 通过。
    nonisolated static func validate881(_ url: URL, ext: String, originalName: String) -> String? {
        let size = ((try? url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize) ?? 0
        if size == 0 { return "\(originalName)：文件是空的，未导入" }
        switch ext {
        case "zip", "cbz":
            do {
                let z = try ReadZip(url: url)
                if z.imageEntries.isEmpty { return "\(originalName)：压缩包里没有图片，未导入为漫画" }
            } catch { return "\(originalName)：\(error.localizedDescription)" }
        case "rar", "cbr":
            if ReadZip.isZip(url) {   // 有的 .cbr 其实是 ZIP
                do {
                    let z = try ReadZip(url: url)
                    if z.imageEntries.isEmpty { return "\(originalName)：压缩包里没有图片，未导入为漫画" }
                } catch { return "\(originalName)：\(error.localizedDescription)" }
            } else {
                guard ReadRar.isRar(url) else { return "\(originalName)：不是有效的 RAR / CBR 文件" }
                do {
                    let r = try ReadRar(url: url)
                    if r.imageEntries.isEmpty { return "\(originalName)：RAR 里没有图片，未导入为漫画" }
                } catch { return "\(originalName)：\(error.localizedDescription)" }
            }
        case "epub":
            do {
                let z = try ReadZip(url: url)
                let hasOPF = z.entries.contains { $0.name.lowercased().hasSuffix(".opf") }
                if !hasOPF { return "\(originalName)：不是有效的 EPUB（缺 OPF），未导入" }
            } catch { return "\(originalName)：\(error.localizedDescription)" }
        case "pdf":
            guard let doc = PDFDocument(url: url), doc.pageCount > 0 else {
                return "\(originalName)：PDF 打不开或没有页面（可能有密码），未导入"
            }
        default:
            return "\(originalName)：不支持的格式（仅 CBZ / CBR / ZIP / RAR / EPUB / PDF）"
        }
        return nil
    }

    /// 导入一批文件；pdf 按当前页（漫画 / 电子书）归类（881 已在导入页明说）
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
        // 881 不支持的扩展名不再误归 PDF；分卷 RAR 按原文件名判（副本名是 hash，判不出来）
        if !["cbz", "cbr", "zip", "rar", "epub", "pdf"].contains(ext) {
            if ok { src.stopAccessingSecurityScopedResource() }
            imp.track(bid + "|bad881|" + UUID().uuidString, name: name, kind: kind, stage: .failed,
                      error: "\(name)：不支持的格式（仅 CBZ / CBR / ZIP / RAR / EPUB / PDF）")
            return
        }
        if ["rar", "cbr"].contains(ext), ReadRar.looksMultiVolume(name) {
            if ok { src.stopAccessingSecurityScopedResource() }
            imp.track(bid + "|bad881|" + UUID().uuidString, name: name, kind: kind, stage: .failed,
                      error: "\(name)：分卷 RAR 暂不支持，请合并成一个文件")
            return
        }
        // 同名同大小导入过 / 正在导入：跳过并明说（881 原报「完成」看不出是跳过）
        if inFlight881.contains(bid) {
            if ok { src.stopAccessingSecurityScopedResource() }
            imp.track(bid + "|dup881|" + UUID().uuidString, name: name, kind: kind, stage: .skipped,
                      error: "\(name)：正在导入，跳过重复")
            return
        }
        if ReadingStore.shared.book(bid) != nil || ReadingStore.shared.books.contains(where: { $0.id == bid }) {
            if ok { src.stopAccessingSecurityScopedResource() }
            imp.track(bid + "|dup881|" + UUID().uuidString, name: name, kind: kind, stage: .skipped,
                      error: "\(name)：已导入过，跳过重复")
            return
        }
        inFlight881.insert(bid)
        imp.track(bid, name: name, kind: kind, stage: .copying)
        let stored = ReadExt.hash(bid) + "." + (ext.isEmpty ? "bin" : ext)
        let dst = dir.appendingPathComponent(stored)
        Task {
            // 881 先拷临时副本、校验内容通过才落正式位置；失败清临时副本、不入库、不报成功
            let err: String? = await Task.detached(priority: .utility) { () -> String? in
                defer { if ok { src.stopAccessingSecurityScopedResource() } }
                let fm = FileManager.default
                let tmp = dst.deletingLastPathComponent()
                    .appendingPathComponent(".tmp881-" + UUID().uuidString + "." + (ext.isEmpty ? "bin" : ext))
                defer { try? fm.removeItem(at: tmp) }
                var coordErr: NSError?
                var copyErr: Error?
                NSFileCoordinator().coordinate(readingItemAt: src, options: .withoutChanges, error: &coordErr) { u in
                    do { try fm.copyItem(at: u, to: tmp) } catch { copyErr = error }
                }
                if let e = copyErr ?? coordErr { return "\(name)：复制失败（\(e.localizedDescription)）" }
                if let v = Self.validate881(tmp, ext: ext, originalName: name) { return v }
                do {
                    try? fm.removeItem(at: dst)
                    try fm.moveItem(at: tmp, to: dst)
                } catch { return "\(name)：保存失败（\(error.localizedDescription)）" }
                return nil
            }.value
            if let err {
                inFlight881.remove(bid)
                imp.track(bid, name: name, kind: kind, stage: .failed, error: err)
                return
            }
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
            inFlight881.remove(bid)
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
    @State private var importError881: String?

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
                row(icon: "plus", tint: .blue, title: "从「文件」导入书籍",
                    sub: "CBZ / CBR / EPUB / PDF，可多选；PDF 按当前「\(kind.title)」页归类")
            }
            .buttonStyle(.plain)
            if let importError881 {
                Text(importError881).font(.footnote).foregroundStyle(.red)
            }
            Text("选好后进「扫描详情」：排队 → 读取中 → 补全资料 → 完成\n导入的文件复制到本机，离线可读")
                .font(.footnote).foregroundStyle(.secondary)
            Spacer(minLength: 0)
        }
        .padding(20)
        .sheetSize623(.fixed)   // 623 固定62%可上拉large
        .presentationBackground { ReadImportSheetGlassBackground() }
        .fileImporter(isPresented: $picking, allowedContentTypes: ReadImported.types, allowsMultipleSelection: true) { r in
            switch r {
            case .success(let urls):
                if !urls.isEmpty {
                    importError881 = nil
                    ReadImported.run(urls, pdfKind: kind)
                    dismiss()
                }
            case .failure(let e):
                // 881 用户取消静默；真失败明说
                if !isReadingImportCancel881(e) { importError881 = "导入失败：\(e.localizedDescription)" }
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

/// 881 fileImporter 取消判定：用户取消静默，真失败才报错
func isReadingImportCancel881(_ e: Error) -> Bool {
    if let c = e as? CocoaError, c.code == .userCancelled { return true }
    if let u = e as? URLError, u.code == .cancelled { return true }
    return (e as NSError).code == NSUserCancelledError
}
