import SwiftUI
import UIKit
import Combine
import CryptoKit

// MARK: - 阅 ⇄ Hark 影音 桥接层 1.23.251
// 「阅」原代码（Player/App/Yue/ 里 YUE 前缀的文件）原样使用，界面一行不改。
// 这里只做数据：把阅读频道 ReadingStore 里已经扫描好的网盘电子书（文件源里的电子书文件夹、本机导入的电子书）
// 变成阅的 Book，和阅自己导入的书放在同一个 Library.books 里。
// - 第一次打开时从网盘下载到原来的阅读缓存（ReadingFiles），再用阅自己的解析器（BookParser / EPUBParser）解析进 Application Support/Yue/Books/<id>/
// - 进度写回原来的电子书进度（ReadingStore.setProgress），其他页面的「继续阅读」照常显示
// - 网盘书的手动修改（书名、作者、简介、封面）和解析结果存在 Application Support/Yue/drive.json，不进阅的 library.json
// - 书库里「删除」网盘书 = 移出阅读库，网盘上的文件不动

@MainActor
enum YUEBridge {
    /// 阅的书库（本机导入 + 网盘电子书），整个 App 只有这一份
    static let library = YUELibrary()
    static let stats = YUEReadingStats()

    private struct Src { let sid: UUID; let chapter: ReadChapter; let bookId: String; let format: YUEBookFormat }

    private static var ids: Set<UUID> = []
    private static var rid: [UUID: String] = [:]          // 阅 id → ReadingStore 进度 id（单本 = 书 id；系列某一卷 = 书 id#文件 id）
    private static var srcs: [UUID: Src] = [:]
    private static var cache: [String: YUEBook] = loadCache()   // 打开过 / 改过的网盘书（键 = 进度 id）
    private static var coverHex: [String: Int] = UserDefaults.standard.dictionary(forKey: "yue.driveCoverHex") as? [String: Int] ?? [:]
    private static var inflight: [UUID: Task<YUEBook, Error>] = [:]
    private static var bag: Set<AnyCancellable> = []
    private static var started = false
    private static var coverQueue: [UUID] = []
    private static var coverTask: Task<Void, Never>?
    nonisolated static let driveCoverFile = "cover-drive.jpg"

    static func isBridged(_ id: UUID) -> Bool { ids.contains(id) }

    static func start() {
        guard !started else { return }
        started = true
        if let n = cacheNotice937 { library.corruptNotice937 = n; library.importError = n }   // 937 损坏明说
        // 原 YueApp.init：注册导入过的自定义字体
        YUEFontManager.shared.registerAllImportedFonts()
        resync()
        ReadingStore.shared.$books.dropFirst().debounce(for: .seconds(0.4), scheduler: RunLoop.main)
            .sink { _ in Task { @MainActor in resync() } }
            .store(in: &bag)
        NotificationCenter.default.publisher(for: ReadingCovers.ready)
            .sink { _ in Task { @MainActor in for id in ids where needsCover(id) { enqueueCover(id) } } }
            .store(in: &bag)
    }

    static func uuid(_ s: String) -> UUID {
        var b = Array(SHA256.hash(data: Data(("yue|" + s).utf8)).prefix(16))
        b[6] = (b[6] & 0x0F) | 0x50; b[8] = (b[8] & 0x3F) | 0x80
        return UUID(uuid: (b[0], b[1], b[2], b[3], b[4], b[5], b[6], b[7], b[8], b[9], b[10], b[11], b[12], b[13], b[14], b[15]))
    }

    private static func format(_ f: ReadFormat) -> YUEBookFormat? {
        switch f {
        case .epub: return .epub
        case .pdf: return .pdf
        case .txt: return .txt
        default: return nil
        }
    }

    // MARK: 缓存（drive.json）

    private static var cacheURL: URL { YUEFileLocations.documents.appendingPathComponent("drive.json") }
    /// 937 drive.json 损坏提示（start 时转到 library 明说）；备份失败则暂停写 drive.json
    private static var cacheNotice937: String?
    private static var cacheBlocked937 = false
    private static func loadCache() -> [String: YUEBook] {
        let url = YUEFileLocations.documents.appendingPathComponent("drive.json")
        guard let d = try? Data(contentsOf: url) else {
            if FileManager.default.fileExists(atPath: url.path) {
                cacheBlocked937 = true
                cacheNotice937 = "网盘书缓存文件读不出来，已暂停写入以免覆盖原件，请重启 App 再试。"
            }
            return [:]
        }
        if let m = try? JSONDecoder().decode([String: YUEBook].self, from: d) { return m }
        // 937 损坏：逐本抢救 + 备份原件 + 明说，不再静默清缓存覆盖
        var salvaged: [String: YUEBook] = [:]
        if let obj = (try? JSONSerialization.jsonObject(with: d)) as? [String: Any] {
            for (k, v) in obj {
                if let data = try? JSONSerialization.data(withJSONObject: v),
                   let b = try? JSONDecoder().decode(YUEBook.self, from: data) { salvaged[k] = b }
            }
        }
        do {
            let bak = try YUECorruptBackup937.backup(url)
            cacheNotice937 = "网盘书缓存文件损坏，已备份原件（\(bak?.lastPathComponent ?? "备份")），抢救回 \(salvaged.count) 本。备份不会自动删除。"
        } catch {
            cacheBlocked937 = true
            cacheNotice937 = "网盘书缓存文件损坏且备份失败（\(error.localizedDescription)），已暂停写入以免覆盖原件，抢救回 \(salvaged.count) 本。"
        }
        return salvaged
    }
    private static var cacheSave: Task<Void, Never>?
    private static func saveCache() {
        guard !cacheBlocked937 else { return }   // 937 损坏未备份：不覆盖原件
        cacheSave?.cancel()
        let m = cache, url = cacheURL
        cacheSave = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 500_000_000)
            guard !Task.isCancelled else { return }
            await Task.detached(priority: .utility) {
                if let d = try? JSONEncoder().encode(m) { try? d.write(to: url, options: .atomic) }
            }.value
        }
    }

    // MARK: ReadingStore → 阅的 Book

    /// 937 占位章标题：详情目录不再显示「共 0 章」误导，明说打开后解析
    static let placeholderChapter937 = "打开后解析章节"
    static func isPlaceholder937(_ b: YUEBook) -> Bool {
        (b.sourceKey?.hasPrefix("hark|") ?? false) && b.chapters.count == 1
            && b.chapters[0].title == placeholderChapter937 && b.chapters[0].text.isEmpty && b.chapters[0].href == nil
    }

    /// 还没打开过的网盘书：只有书名 / 作者 / 封面，章节等第一次打开时解析
    private static func placeholder(id: UUID, readId: String, title: String, author: String?, format: YUEBookFormat, added: Date) -> YUEBook {
        var b = YUEBook(id: id, title: title, author: (author?.isEmpty == false ? author! : "未知作者"),
                        coverHex: YUEBookParser.stableColor(for: title),
                        chapters: [YUEChapter(id: 0, title: placeholderChapter937, text: "")],   // 937 占位章，详情不显共0章
                        addedAt: added, format: format, sourceKey: "hark|" + readId,
                        summary: "网盘书，第一次打开时下载并解析章节。")
        let cover = YUEFileLocations.bookDirectoryURL(for: id).appendingPathComponent(driveCoverFile)
        if FileManager.default.fileExists(atPath: cover.path) {
            b.coverFile = driveCoverFile
            if let h = coverHex[readId] { b.coverHex = UInt32(truncatingIfNeeded: h) }
        }
        return b
    }

    /// 从 ReadingStore 重建网盘电子书（书单变化时跑；翻页不跑）
    static func resync() {
        let store = ReadingStore.shared
        var fresh: [YUEBook] = []
        var newIds = Set<UUID>()
        var map: [UUID: String] = [:]
        var newSrcs: [UUID: Src] = [:]
        for rb in store.list(.ebook) {
            for (i, c) in rb.chapters.enumerated() {
                guard let fmt = format(c.format) else { continue }
                let r = rb.isSeries ? rb.id + "#" + c.file.id : rb.id
                let id = uuid(r)
                guard !newIds.contains(id) else { continue }
                let series = ReadingMeta.displayTitle(rb)
                let title = !rb.isSeries ? series : (c.title.contains(series) ? c.title : series + " " + c.title)
                let b = cache[r] ?? placeholder(id: id, readId: r, title: title, author: rb.author, format: fmt,
                                                 added: rb.added.addingTimeInterval(Double(i) * 0.001))
                fresh.append(b); newIds.insert(id); map[id] = r
                newSrcs[id] = Src(sid: c.sid ?? rb.sourceId, chapter: c, bookId: rb.id, format: fmt)
            }
        }
        let old = ids
        ids = newIds; rid = map; srcs = newSrcs
        let local = library.books.filter { !old.contains($0.id) && !newIds.contains($0.id) }
        let current = library.books.filter { newIds.contains($0.id) }
        if current != fresh || library.books.count != local.count + fresh.count {
            library.books = local + fresh
        }
        // 阅读进度：ReadingStore 里更新的（别处读过 / 旧版阅读器的进度）带进阅
        for (id, r) in map {
            guard let p = store.prog(r) else { continue }
            let mine = library.progress[id]
            if let last = mine?.lastRead, p.updated.timeIntervalSince(last) < 5 { continue }
            let pdf = srcs[id]?.format == .pdf
            library.progress[id] = YUEProgress(chapter: pdf ? max(0, p.page) : max(0, p.chapter),
                                               offset: pdf ? 0 : min(1, max(0, p.fraction)), lastRead: p.updated)
        }
        for id in newIds where needsCover(id) { enqueueCover(id) }
    }

    // MARK: 封面（阅读频道的封面缓存 ReadingCovers → Books/<id>/cover-drive.jpg）

    private static func needsCover(_ id: UUID) -> Bool {
        guard let b = library.books.first(where: { $0.id == id }) else { return false }
        return b.coverFile == nil && (b.chapters.isEmpty || isPlaceholder937(b))   // 937 占位书也要补封面
    }

    private static func enqueueCover(_ id: UUID) {
        guard !coverQueue.contains(id) else { return }
        coverQueue.append(id)
        guard coverTask == nil else { return }
        coverTask = Task { @MainActor in
            while !coverQueue.isEmpty {
                let id = coverQueue.removeFirst()
                guard needsCover(id), let r = rid[id], let s = srcs[id], let rb = ReadingStore.shared.book(s.bookId) else { continue }
                var img = ReadingCovers.cached(rb.id)
                if img == nil { img = await ReadingCovers.load(rb) }
                guard let img, let data = img.jpegData(compressionQuality: 0.9) else { continue }
                let dir = YUEFileLocations.bookDirectory(for: id)
                let stored = await Task.detached(priority: .utility) {
                    YUECoverArt.store(data, in: dir, fileName: driveCoverFile)
                }.value
                guard let stored, let i = library.books.firstIndex(where: { $0.id == id }), library.books[i].coverFile == nil else { continue }
                library.books[i].coverFile = stored.file
                library.books[i].coverHex = stored.hex
                coverHex[r] = Int(stored.hex)
                UserDefaults.standard.set(coverHex, forKey: "yue.driveCoverHex")
                if cache[r] != nil { cache[r] = library.books[i]; saveCache() }
            }
            coverTask = nil
        }
    }

    // MARK: 打开：需要时从网盘下载（ReadingFiles 缓存），再用阅的解析器解析

    /// 阅读器打开这本书前要不要先下载 / 解析
    static func needsOpen(_ id: UUID) -> Bool {
        guard ids.contains(id) else { return false }
        guard let b = library.books.first(where: { $0.id == id }) else { return true }
        if b.chapters.isEmpty || isPlaceholder937(b) { return true }   // 937 占位书打开要先下载解析
        if let u = b.fileURL, !FileManager.default.fileExists(atPath: u.path) { return true }   // 解析结果被清掉了
        return false
    }

    /// 937 打开网盘书：onProgress937 报下载进度（nil=总量未知/解析中）；cancelOpen937 可取消下载
    static func open(_ id: UUID, onProgress937: (@MainActor (Double?) -> Void)? = nil) async throws -> YUEBook {
        if !needsOpen(id), let b = library.books.first(where: { $0.id == id }) { return b }
        if let t = inflight[id] { return try await t.value }
        let t = Task<YUEBook, Error> { @MainActor in try await materialize(id, onProgress937: onProgress937) }
        inflight[id] = t
        defer { inflight[id] = nil }
        return try await withTaskCancellationHandler { try await t.value } onCancel: { t.cancel() }
    }

    /// 937 取消正在进行的网盘书下载/解析
    static func cancelOpen937(_ id: UUID) { inflight[id]?.cancel() }

    private static func materialize(_ id: UUID, onProgress937: (@MainActor (Double?) -> Void)? = nil) async throws -> YUEBook {
        guard let s = srcs[id], let r = rid[id] else { throw AppError.message("这本书已不在阅读库里") }
        let url = try await ReadingFiles.local(s.sid, s.chapter.file, onProgress937: onProgress937)
        try Task.checkCancellation()   // 937 下载完、解析前也可取消
        onProgress937?(nil)
        let fmt = s.format
        let parsed: YUEBook
        do {
            parsed = try await Task.detached(priority: .userInitiated) { try parse(url, format: fmt, id: id) }.value
        } catch {
            ReadingFiles.invalidate(s.sid, s.chapter.file)
            throw error
        }
        let base = library.books.first(where: { $0.id == id }) ?? cache[r] ?? parsed
        var b = parsed
        b.id = id
        b.title = base.title
        b.addedAt = base.addedAt
        b.sourceKey = "hark|" + r
        if !base.author.isEmpty, base.author != "未知作者" { b.author = base.author }
        if let v = base.summary, !v.isEmpty, !isPlaceholder937(base) { b.summary = v }   // 937 占位提示不落进真书
        if let v = base.publisher, !v.isEmpty { b.publisher = v }
        if let f = base.coverFile, f != YUEBookParser.coverFileName, f != driveCoverFile || b.coverFile == nil {
            b.coverFile = f; b.coverHex = base.coverHex      // 用户换过的封面 / 原来就有的网盘封面
        }
        if b.coverFile == nil { b.coverHex = base.coverHex }
        b.metadataFetched = base.metadataFetched
        b.isFavorite = base.isFavorite          // 482 收藏状态不被解析重建冲掉
        b.favoritedAt = base.favoritedAt
        cache[r] = b
        saveCache()
        if let i = library.books.firstIndex(where: { $0.id == id }) { library.books[i] = b } else { library.books.append(b) }
        // ReadingStore 的进度（章节号）超出阅的章节数时夹到范围内
        if var p = library.progress[id] {
            let n = b.format == .pdf ? max(1, b.pageCount ?? 1) : max(1, b.chapters.count)
            p.chapter = min(max(0, p.chapter), n - 1)
            library.progress[id] = p
        }
        return b
    }

    /// 后台：把下载好的文件解析成阅的 Book（文件放 Application Support/Yue/Books/<id>/）
    nonisolated private static func parse(_ url: URL, format: YUEBookFormat, id: UUID) throws -> YUEBook {
        let fm = FileManager.default
        try? fm.removeItem(at: YUEFileLocations.bookDirectoryURL(for: id).appendingPathComponent(YUEBookParser.pdfFileName))
        switch format {
        case .epub:
            let dir = YUEFileLocations.bookDirectory(for: id)
            // 123 等网盘里是解开的 EPUB 文件夹：ReadingFiles 缓存里是占位文件 + epub-<hash>/ 目录
            let exploded = url.deletingLastPathComponent()
                .appendingPathComponent("epub-" + url.deletingPathExtension().lastPathComponent, isDirectory: true)
            let r: YUEEPUBParser.Result
            if (try? Data(contentsOf: url)) == Data("exploded".utf8), fm.fileExists(atPath: exploded.path) {
                for item in (try? fm.contentsOfDirectory(at: exploded, includingPropertiesForKeys: nil)) ?? [] {
                    let to = dir.appendingPathComponent(item.lastPathComponent)
                    try? fm.removeItem(at: to)
                    try fm.copyItem(at: item, to: to)
                }
                r = try YUEEPUBParser.parse(extractedDirectory: dir)
            } else {
                r = try YUEEPUBParser.parse(epubURL: url, extractTo: dir)
            }
            // 同 BookParser.makeEPUB（那个是 private）
            var chs: [YUEChapter] = []
            for c in r.chapters {
                guard let path = c.hrefPath else { continue }
                let text = YUEHTMLText.plainText(fileURL: dir.appendingPathComponent(path))
                chs.append(YUEChapter(id: chs.count, title: c.title, text: text, href: path))
            }
            guard !chs.isEmpty else { throw YUEEPUBError.emptySpine }
            var cover: YUECoverArt.StoredCover?
            if let d = r.coverData { cover = YUECoverArt.store(d, in: dir, fileName: YUEBookParser.coverFileName) }
            let title = r.title.isEmpty ? "未命名" : r.title
            return YUEBook(id: id, title: title, author: r.author.isEmpty ? "未知作者" : r.author,
                           coverHex: cover?.hex ?? YUEBookParser.stableColor(for: title),
                           chapters: chs, format: .epub, fileName: r.opfPath,
                           coverFile: cover?.file, summary: r.summary, publisher: r.publisher)
        case .pdf, .txt:
            // BookParser 按扩展名分格式：缓存文件扩展名不对时先链接 / 拷成正确扩展名
            var src = url
            if YUEBookFormat(fileExtension: url.pathExtension) != format {
                src = YUEFileLocations.newTempFile(extension: format.rawValue)
                try fm.copyItem(at: url, to: src)
            }
            defer { if src != url { try? fm.removeItem(at: src) } }
            return try YUEBookParser.makeBook(id: id, from: src, sourceKey: nil)
        }
    }

    // MARK: Library 写回

    /// 还没打开过的网盘书：书架上的「已读 x%」用 ReadingStore 的进度
    static func placeholderPercent(_ b: YUEBook) -> Double? {
        guard ids.contains(b.id), b.chapters.isEmpty || isPlaceholder937(b), let r = rid[b.id], let p = ReadingStore.shared.prog(r) else { return nil }   // 937
        return min(1, max(0, p.percent))
    }

    static func didSetProgress(_ b: YUEBook, chapter: Int, offset: Double) {
        guard let r = rid[b.id], !b.chapters.isEmpty, !isPlaceholder937(b) else { return }   // 937 占位章不写进度
        var p = ReadingStore.shared.prog(r) ?? ReadProgress()
        if b.format == .pdf {
            p.chapter = 0; p.page = max(0, chapter); p.pages = b.pageCount ?? 0; p.fraction = 0
        } else {
            p.chapter = max(0, chapter); p.fraction = min(1, max(0, offset)); p.page = 0; p.pages = 0
        }
        p.percent = library.percent(of: b)
        ReadingStore.shared.setProgress(r, p)
    }

    /// 编辑信息（书名 / 作者 / 简介 / 封面）后：网盘书存进 drive.json
    static func didUpdate(_ b: YUEBook) {
        guard let r = rid[b.id] else { return }
        cache[r] = b
        saveCache()
    }

    /// 书库「删除」网盘书：移出阅读库（ReadingStore），网盘上的文件不动
    static func delete(_ b: YUEBook) {
        guard let r = rid[b.id] else { return }
        ids.remove(b.id)
        cache[r] = nil
        saveCache()
        ReadingStore.shared.removeEbook(r)
    }

    /// 阅读频道其他入口（搜索结果、系列页等）打开电子书：找到对应的阅 Book
    static func book(for rb: ReadBook, chapter: Int?) -> YUEBook? {
        start()
        let b = ReadingStore.shared.book(rb.id) ?? rb
        var r = b.id
        if b.isSeries {
            guard !b.chapters.isEmpty else { return nil }   // 937 空系列不再越界崩/白屏
            let i = chapter ?? ReadingStore.shared.prog(b.id)?.chapterIndex(in: b) ?? 0
            r = b.id + "#" + b.chapters[min(max(0, i), b.chapters.count - 1)].file.id
        }
        let u = uuid(r)
        if !ids.contains(u) { resync() }
        return library.books.first { $0.id == u }
    }
}

// MARK: - 阅读器前的下载 / 解析（只有还没打开过的网盘书会看到）

// 961 frontend 崩溃避让：Gate 去泛型（唯一调用方本就传 AnyView）、状态枚举移文件作用域、
// 进度改 @MainActor 盒子（闭包只捕获盒引用，不再捕获 Binding/@State）、
// task 提根部、删 if true 条件内容。功能/文案/布局不变。
private enum YUEGateState961 { case ready(YUEBook), empty, loading }

@MainActor
private final class YUEProgressBox961: ObservableObject {
    @Published var value: Double? = nil
}

struct YUEBridgeGate: View {
    @EnvironmentObject var library: YUELibrary
    @Environment(\.dismiss) private var dismiss
    let book: YUEBook
    let content: (YUEBook) -> AnyView
    @State private var ready: YUEBook?
    @State private var failure: String?
    @StateObject private var progressBox961 = YUEProgressBox961()
    @State private var attempt937 = 0
    @State private var cancelled937 = false

    private var state961: YUEGateState961 {
        if let ready { return .ready(ready) }
        if !YUEBridge.needsOpen(book.id) {
            if let b = library.books.first(where: { $0.id == book.id }),
               !b.chapters.isEmpty, !YUEBridge.isPlaceholder937(b) {
                return .ready(b)
            }
            return .empty
        }
        return .loading
    }

    var body: AnyView {
        AnyView(content961.task(id: attempt937) { await load961() })
    }

    private var content961: AnyView {
        switch state961 {
        case .ready(let b): return content(b)
        case .empty: return AnyView(emptyView957)
        case .loading: return loadingView957
        }
    }

    private var emptyView957: some View {
        VStack(spacing: 16) {
            Image(systemName: "book.closed").font(.system(size: 34)).foregroundStyle(.secondary)
            Text("《\(book.title)》没有可阅读的章节，可能是文件损坏或内容为空。")
                .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            Button("关闭") { dismiss() }
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground).ignoresSafeArea())
    }

    private var loadingView957: AnyView {
        if let failure { return AnyView(failureView959(failure)) }
        return AnyView(downloadingView959)
    }

    private func failureView959(_ message: String) -> some View {
        VStack(spacing: 16) {
            Image(systemName: "exclamationmark.triangle").font(.system(size: 34)).foregroundStyle(.secondary)
            Text(message).font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack(spacing: 20) {
                Button("重试") { retry961() }
                Button("关闭") { dismiss() }
            }
            .font(.system(size: 15))
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground).ignoresSafeArea())
        .overlay(alignment: .topLeading) { closeButton959 }
    }

    private var downloadingView959: some View {
        VStack(spacing: 16) {
            ProgressView(value: progressBox961.value)
                .frame(width: 220)
            Text(downloadLabel961)
                .font(.system(size: 13)).foregroundStyle(.secondary)
            Button("取消下载") {
                cancelled937 = true
                YUEBridge.cancelOpen937(book.id)
            }
            .font(.system(size: 15))
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground).ignoresSafeArea())
        .overlay(alignment: .topLeading) { closeButton959 }
    }

    private var downloadLabel961: String {
        if let v = progressBox961.value {
            return "正在下载《\(book.title)》… \(Int(v * 100))%"
        }
        return "正在打开《\(book.title)》…"
    }

    private func retry961() {
        failure = nil
        cancelled937 = false
        progressBox961.value = nil
        attempt937 += 1
    }

    private var closeButton959: some View {
        Button { YUEBridge.cancelOpen937(book.id); dismiss() } label: {
            Image(systemName: "xmark").font(.system(size: 14, weight: .bold))
                .frame(width: 34, height: 34)
                .glass(in: Circle(), interactive: true)
        }
        .foregroundStyle(.primary)
        .accessibilityLabel("关闭")
        .hit44(5)
        .padding(.horizontal, 16).padding(.top, 6)
    }

    @MainActor
    private func load961() async {
        guard ready == nil, failure == nil, YUEBridge.needsOpen(book.id) else { return }
        let box961 = progressBox961
        let onProgress961: @MainActor (Double?) -> Void = { (frac: Double?) in
            box961.value = frac
        }
        do {
            let opened961: YUEBook = try await YUEBridge.open(book.id, onProgress937: onProgress961)
            ready = opened961
        } catch is CancellationError {
            failure = cancelled937 ? "已取消下载。" : "打开已取消。"
        } catch {
            let message961 = cancelled937 ? "已取消下载。" : "打开失败：\(error.localizedDescription)"
            failure = message961
        }
    }
}

// MARK: - 电子书频道（媒体库右上角 电子书）

/// 原 YueApp 做的事：环境里放 Library、ReadingStats，注册自定义字体。
/// 原 App 是整个 App，没有「返回」；这里全屏弹出，在主页 / 书库根页从屏幕左边缘向右滑退出（不加任何可见控件）。
struct YUEEbookChannel: View {
    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var bottomHide734 = YUEBottomHide734.shared   // 734 选择模式藏底栏
    @State private var showSearch752 = false   // 752 电子书内搜索，只搜电子书

    var body: some View {
        // 846 手机/iPad 统一影视同款真系统 TabView 壳（前四媒体库/直播/
        // 来源/设置+搜索圆，与 RootView 一模一样）：原 iPad 自绘胶囊整条套
        // interactive 玻璃吞内层按钮点按、点了没反应，手机系统 TabView 与
        // iPad 两套不一致。媒体库为阅读父级选中，点四项切根 tab 退出全屏
        // （含已选中媒体库重 tap，TabReselect846 接住），搜索仍只搜电子书
        // （752），详情/选择模式藏栏（734 计数器+页内 toolbar 双保险不变）。
        HarkRootTabShell846(
            hidden: bottomHide734.hidden,
            bottomBarOnPad928: true,   // 928 iPad 媒体库菜单回底部（同手机）
            tint: Color(red: 0.165, green: 0.122, blue: 0.09),   // StudyChrome ink #2A1F17，选中项深字
            onSearch: { showSearch752 = true },
            onSelectRoot: { t in HarkRootMenu490.switchTab(t); dismiss() }
        ) {
            YUELibraryView(onExit613: { HarkRootMenu490.switchTab(0); dismiss() })
        }
        .preferredColorScheme(.light)   // 奶油浅底配浅色玻璃（同影视白底页口径）
        .environmentObject(YUEBridge.library)
        .environmentObject(YUEBridge.stats)
        .fullScreenCover(isPresented: $showSearch752) {
            EbookSearch752().environmentObject(YUEBridge.library).environmentObject(YUEBridge.stats).dynamicTypeSize(.large)
        }
        .task { YUEBridge.start() }
        .searchSwipeBackCover813(enabled: { ReadingRoot790.shared.ebookAtRoot || MYZBridge.visibleAtRoot795() }) { dismiss() }   // 813 整页跟手滑出，根标记口径 795 不变
    }
}

/// ReadingReaderHost 里的电子书（搜索结果、系列页等）：直接用阅的阅读器
struct YUEBridgeReader: View {
    let readBook: ReadBook
    let chapter: Int?
    @Environment(\.dismiss) private var dismiss
    @State private var book: YUEBook?

    @State private var notFound937 = false   // 937 外书找不到时明说，不白屏、不静默关
    @State private var attempt937 = 0

    // 961 frontend 崩溃避让：整页异构三分支 AnyView 写死（同 Gate 口径），task 闭包只 await 命名函数
    var body: some View {
        content961
            .environmentObject(YUEBridge.library)
            .environmentObject(YUEBridge.stats)
            .dynamicTypeSize(.large)   // 二级呈现（阅读器）字号锁定
            .task(id: attempt937) { await loadReader961() }
    }

    private var content961: AnyView {
        if let book { return AnyView(YUEBookReader(book: book)) }
        if notFound937 { return AnyView(notFoundView961) }
        return AnyView(loadingView961)
    }

    private var notFoundView961: some View {
        VStack(spacing: 16) {
            Image(systemName: "book.closed").font(.system(size: 34)).foregroundStyle(.secondary)
            Text("《\(readBook.title)》已不在阅读库里，可能已被删除或文件源已移除。")
                .font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)
            HStack(spacing: 20) {
                Button("重试") { notFound937 = false; attempt937 += 1 }
                Button("关闭") { dismiss() }
            }
            .font(.system(size: 15))
        }
        .padding(32)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground).ignoresSafeArea())
    }

    private var loadingView961: some View {
        VStack(spacing: 16) {
            ProgressView()
            Text("正在打开《\(readBook.title)》…").font(.system(size: 13)).foregroundStyle(.secondary)
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(Color(.systemBackground).ignoresSafeArea())
    }

    @MainActor
    private func loadReader961() async {
        guard book == nil else { return }
        if let b = YUEBridge.book(for: readBook, chapter: chapter) {
            book = b
        } else {
            notFound937 = true
        }
    }
}
