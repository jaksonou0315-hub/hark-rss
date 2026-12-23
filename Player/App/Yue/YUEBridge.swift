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
    private static func loadCache() -> [String: YUEBook] {
        guard let d = try? Data(contentsOf: YUEFileLocations.documents.appendingPathComponent("drive.json")),
              let m = try? JSONDecoder().decode([String: YUEBook].self, from: d) else { return [:] }
        return m
    }
    private static var cacheSave: Task<Void, Never>?
    private static func saveCache() {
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

    /// 还没打开过的网盘书：只有书名 / 作者 / 封面，章节等第一次打开时解析
    private static func placeholder(id: UUID, readId: String, title: String, author: String?, format: YUEBookFormat, added: Date) -> YUEBook {
        var b = YUEBook(id: id, title: title, author: (author?.isEmpty == false ? author! : "未知作者"),
                        coverHex: YUEBookParser.stableColor(for: title), chapters: [], addedAt: added,
                        format: format, sourceKey: "hark|" + readId)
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
        return b.coverFile == nil && b.chapters.isEmpty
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
        if b.chapters.isEmpty { return true }
        if let u = b.fileURL, !FileManager.default.fileExists(atPath: u.path) { return true }   // 解析结果被清掉了
        return false
    }

    static func open(_ id: UUID) async throws -> YUEBook {
        if !needsOpen(id), let b = library.books.first(where: { $0.id == id }) { return b }
        if let t = inflight[id] { return try await t.value }
        let t = Task<YUEBook, Error> { @MainActor in try await materialize(id) }
        inflight[id] = t
        defer { inflight[id] = nil }
        return try await t.value
    }

    private static func materialize(_ id: UUID) async throws -> YUEBook {
        guard let s = srcs[id], let r = rid[id] else { throw AppError.message("这本书已不在阅读库里") }
        let url = try await ReadingFiles.local(s.sid, s.chapter.file)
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
        if let v = base.summary, !v.isEmpty { b.summary = v }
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
        guard ids.contains(b.id), b.chapters.isEmpty, let r = rid[b.id], let p = ReadingStore.shared.prog(r) else { return nil }
        return min(1, max(0, p.percent))
    }

    static func didSetProgress(_ b: YUEBook, chapter: Int, offset: Double) {
        guard let r = rid[b.id], !b.chapters.isEmpty else { return }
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
            let i = chapter ?? ReadingStore.shared.prog(b.id)?.chapterIndex(in: b) ?? 0
            r = b.id + "#" + b.chapters[min(max(0, i), b.chapters.count - 1)].file.id
        }
        let u = uuid(r)
        if !ids.contains(u) { resync() }
        return library.books.first { $0.id == u }
    }
}

// MARK: - 阅读器前的下载 / 解析（只有还没打开过的网盘书会看到）

struct YUEBridgeGate<Content: View>: View {
    @EnvironmentObject var library: YUELibrary
    @Environment(\.dismiss) private var dismiss
    let book: YUEBook
    @ViewBuilder let content: (YUEBook) -> Content
    @State private var ready: YUEBook?
    @State private var failure: String?

    var body: some View {
        if let ready {
            content(ready)
        } else if !YUEBridge.needsOpen(book.id) {
            content(library.books.first { $0.id == book.id && !$0.chapters.isEmpty } ?? book)
        } else {
            VStack(spacing: 16) {
                if let failure {
                    Image(systemName: "exclamationmark.triangle").font(.system(size: 34)).foregroundStyle(.secondary)   // 818 largeTitle@large=34 固定
                    Text(failure).font(.system(size: 13)).foregroundStyle(.secondary).multilineTextAlignment(.center)   // 818 footnote@large=13 固定
                    Button("关闭") { dismiss() }
                } else {
                    ProgressView()
                    Text("正在打开《\(book.title)》…").font(.system(size: 13)).foregroundStyle(.secondary)   // 818 同上固定
                }
            }
            .padding(32)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(Color(.systemBackground).ignoresSafeArea())
            .overlay(alignment: .topLeading) {
                Button { dismiss() } label: {
                    Image(systemName: "xmark").font(.system(size: 14, weight: .bold))
                        .frame(width: 34, height: 34)
                        .glass(in: Circle(), interactive: true)
                }
                .foregroundStyle(.primary)
                .accessibilityLabel("关闭")
                .hit44(5)
                .padding(.horizontal, 16).padding(.top, 6)
            }
            .task {
                do { ready = try await YUEBridge.open(book.id) }
                catch { failure = error.localizedDescription }
            }
        }
    }
}

// MARK: - 电子书频道（媒体库右上角 电子书）

/// 原 YueApp 做的事：环境里放 Library、ReadingStats，注册自定义字体。
/// 原 App 是整个 App，没有「返回」；这里全屏弹出，在主页 / 书库根页从屏幕左边缘向右滑退出（不加任何可见控件）。
struct YUEEbookChannel: View {
    @Environment(\.dismiss) private var dismiss
    @Environment(\.horizontalSizeClass) private var sizeClass799
    @ObservedObject private var bottomHide734 = YUEBottomHide734.shared   // 734 选择模式藏底栏
    @State private var showSearch752 = false   // 752 电子书内搜索，只搜电子书
    /// 799 手机底栏真 TabView 当前项：-1 电子书（根 tab 号 0–3 与搜索 4 只作拦截动作，
    /// 永不真选中，点按即退出全屏切根 tab / 打开电子书内搜索，行为同 490）
    @State private var tab799 = -1

    var body: some View {
        Group {
            if sizeClass799 == .regular {
                // 799 iPad 保留 490 自绘胶囊：系统 TabView 在 iPad 底栏浮到顶部中央，
                // 会与阅读频道电子书/漫画胶囊重叠；影视 iPad 同为顶部栏但无此胶囊。
                // 手机端（用户截图口径）走下面真 TabView 与影视完全同款。
                YUELibraryView(onExit613: { HarkRootMenu490.switchTab(0); dismiss() })
                    .harkBottomMenu490(items: [
                        // 816 底栏四项统一：媒体库（阅读父级，选中）/直播/来源/设置，电子书页与功能不变
                        HarkBottomMenuItem490(id: "library", title: "媒体库", icon: "play.rectangle.fill", selected: true) {
                            HarkRootMenu490.switchTab(0); dismiss()
                        },
                        HarkBottomMenuItem490(id: "live", title: "直播", icon: "antenna.radiowaves.left.and.right", selected: false) {
                            HarkRootMenu490.switchTab(1); dismiss()
                        },
                        HarkBottomMenuItem490(id: "sources", title: "来源", icon: "externaldrive.fill", selected: false) {
                            HarkRootMenu490.switchTab(2); dismiss()
                        },
                        HarkBottomMenuItem490(id: "settings", title: "设置", icon: "gearshape", selected: false) {
                            HarkRootMenu490.switchTab(3); dismiss()
                        },
                    ], onSearch: { showSearch752 = true }, hidden: bottomHide734.hidden)
            } else {
                tabView799
            }
        }
            .environmentObject(YUEBridge.library)
            .environmentObject(YUEBridge.stats)
            .fullScreenCover(isPresented: $showSearch752) {
                EbookSearch752().environmentObject(YUEBridge.library).environmentObject(YUEBridge.stats).dynamicTypeSize(.large)
            }
            .task { YUEBridge.start() }
            .searchSwipeBackCover813(enabled: { ReadingRoot790.shared.ebookAtRoot || MYZBridge.visibleAtRoot795() }) { dismiss() }   // 813 整页跟手滑出，根标记口径 795 不变
    }

    /// 799 手机电子书底栏与影视完全同款：不再自绘仿制胶囊，直接用根视图同款
    /// 系统 TabView（iOS 26 液态玻璃主胶囊 + 右侧独立搜索圆、选中高亮胶囊、
    /// expandedTabBar684 始终展开不缩小 + searchTabSelection 搜索独立圆，
    /// noBars669 去色块/滚动边缘模糊，全部与 RootView 同一口径）。
    /// 条目比影视多「电子书」当前项（行为不变）：媒体库/文件源/服务器/设置
    /// 点按拦截选择、退出全屏切根 tab；搜索 role 点按拦截、打开 752 电子书内
    /// 搜索（只搜小说，返回原页），四项与搜索永不真选中、内容为空占位。
    /// 主页/书架/收藏/我的书籍/继续阅读在电子书 tab 的导航栈内底栏恒显；
    /// 详情页/选择模式经 bottomHide734 计数器藏栏（详情与书架页另挂
    /// toolbar tabBar 隐藏双保险，同影视 DetailView 口径）；阅读器 cover 无栏。
    private var tabView799: some View {
        TabView(selection: Binding(
            get: { tab799 },
            set: { new in
                switch new {
                case -1:
                    tab799 = -1
                case 4:
                    showSearch752 = true   // 752 只搜电子书，不进全局搜索
                default:
                    HarkRootMenu490.switchTab(new); dismiss()
                }
            })) {
            // 816 四项：媒体库项承载电子书内容（阅读父级选中，点按拦截退出切根媒体库）
            // 818 媒体库是选中项，点已选中项不触发 selection setter（原死钮）；
            // 选中值口径不变保高亮，重 tap 由 TabReselect818 转发 delegate 的
            // didSelect 接住退出（其余三项+搜索仍走 setter 拦截，口径不变）
            Tab("媒体库", systemImage: "play.rectangle.fill", value: -1) {
                YUELibraryView(onExit613: { HarkRootMenu490.switchTab(0); dismiss() })
                    .background { TabReselect818 { HarkRootMenu490.switchTab(0); dismiss() } }
            }
            Tab("直播", systemImage: "antenna.radiowaves.left.and.right", value: 1) { Color.clear }
            Tab("来源", systemImage: "externaldrive.fill", value: 2) { Color.clear }
            Tab("设置", systemImage: "gearshape", value: 3) { Color.clear }
            Tab("搜索", systemImage: "magnifyingglass", value: 4, role: .search) { Color.clear }
        }
        .expandedTabBar684()   // 与 RootView 同：始终展开 + 搜索独立圆
        .noBars669()           // 与 RootView 同：去顶底色块/滚动边缘模糊
        .toolbar(bottomHide734.hidden ? .hidden : .visible, for: .tabBar)
        .preferredColorScheme(.light)   // 奶油浅底配浅色玻璃（同影视白底页口径）
        .tint(Color(red: 0.165, green: 0.122, blue: 0.09))   // StudyChrome ink #2A1F17，选中项深字
    }
}

// MARK: - 818 电子书底栏媒体库重 tap 拦截
//
// 媒体库 tab value=-1 且为选中项：点已选中项 TabView 不调用 selection
// setter，原点媒体库无反应（死钮）。改选中值会丢选中高亮/内容对应，
// 故选中口径不动，改在 UITabBarController delegate 层接 didSelect
// （重 tap 已选中项 UIKit 照样回调 didSelect）：代理转发 SwiftUI 原
// delegate 全部方法，只在选中第一项（媒体库）时额外执行退出动作。
// 代理只装在电子书频道自己的 TabView 上（从内容视图 responder 链
// 向上找最近的 UITabBarController），拆除时还原原 delegate；
// 漫画/iPad 自绘底栏不走这里，不动。

private final class TabReselectProxy818: NSObject, UITabBarControllerDelegate {
    weak var original: UITabBarControllerDelegate?
    var onReselectFirst: () -> Void = {}

    func tabBarController(_ tabBarController: UITabBarController, shouldSelect viewController: UIViewController) -> Bool {
        original?.tabBarController?(tabBarController, shouldSelect: viewController) ?? true
    }
    func tabBarController(_ tabBarController: UITabBarController, didSelect viewController: UIViewController) {
        original?.tabBarController?(tabBarController, didSelect: viewController)
        if viewController === tabBarController.viewControllers?.first { onReselectFirst() }
    }
    func tabBarController(_ tabBarController: UITabBarController, willBeginCustomizing viewControllers: [UIViewController]) {
        original?.tabBarController?(tabBarController, willBeginCustomizing: viewControllers)
    }
    func tabBarController(_ tabBarController: UITabBarController, willEndCustomizing viewControllers: [UIViewController], changed: Bool) {
        original?.tabBarController?(tabBarController, willEndCustomizing: viewControllers, changed: changed)
    }
    func tabBarController(_ tabBarController: UITabBarController, didEndCustomizing viewControllers: [UIViewController], changed: Bool) {
        original?.tabBarController?(tabBarController, didEndCustomizing: viewControllers, changed: changed)
    }
    func tabBarControllerSupportedInterfaceOrientations(_ tabBarController: UITabBarController) -> UIInterfaceOrientationMask {
        original?.tabBarControllerSupportedInterfaceOrientations?(tabBarController) ?? .all
    }
    func tabBarControllerPreferredInterfaceOrientationForPresentation(_ tabBarController: UITabBarController) -> UIInterfaceOrientation {
        original?.tabBarControllerPreferredInterfaceOrientationForPresentation?(tabBarController) ?? .portrait
    }
    func tabBarController(_ tabBarController: UITabBarController,
                          animationControllerForTransitionFrom fromVC: UIViewController,
                          to toVC: UIViewController) -> UIViewControllerAnimatedTransitioning? {
        original?.tabBarController?(tabBarController, animationControllerForTransitionFrom: fromVC, to: toVC)
    }
    func tabBarController(_ tabBarController: UITabBarController,
                          interactionControllerFor animationController: UIViewControllerAnimatedTransitioning) -> UIViewControllerInteractiveTransitioning? {
        original?.tabBarController?(tabBarController, interactionControllerFor: animationController)
    }
}

private struct TabReselect818: UIViewRepresentable {
    var onReselect: () -> Void

    final class Coordinator {
        let proxy = TabReselectProxy818()
        weak var installedOn: UITabBarController?
        var onReselect: () -> Void = {} {
            didSet { proxy.onReselectFirst = onReselect }
        }

        func install(from view: UIView) {
            var responder: UIResponder? = view
            while let current = responder {
                if let tabController = current as? UITabBarController {
                    if tabController.delegate === proxy { installedOn = tabController; return }
                    var original = tabController.delegate
                    if let stale = original as? TabReselectProxy818 { original = stale.original }
                    proxy.original = original
                    tabController.delegate = proxy
                    installedOn = tabController
                    return
                }
                responder = current.next
            }
        }

        func uninstall() {
            if let tabController = installedOn, tabController.delegate === proxy {
                tabController.delegate = proxy.original
            }
            installedOn = nil
        }
    }

    func makeCoordinator() -> Coordinator { Coordinator() }

    func makeUIView(context: Context) -> TabReselectHost818 {
        let view = TabReselectHost818()
        view.coordinator = context.coordinator
        context.coordinator.onReselect = onReselect
        return view
    }

    func updateUIView(_ uiView: TabReselectHost818, context: Context) {
        uiView.coordinator = context.coordinator
        context.coordinator.onReselect = onReselect
        context.coordinator.install(from: uiView)   // SwiftUI 若重设 delegate，下次更新再装回
    }

    static func dismantleUIView(_ uiView: TabReselectHost818, coordinator: Coordinator) {
        coordinator.uninstall()
    }
}

private final class TabReselectHost818: UIView {
    weak var coordinator: TabReselect818.Coordinator?
    override init(frame: CGRect) {
        super.init(frame: frame)
        isUserInteractionEnabled = false
        backgroundColor = .clear
    }
    required init?(coder: NSCoder) { fatalError("init(coder:) has not been implemented") }
    override func didMoveToWindow() {
        super.didMoveToWindow()
        guard window != nil else { return }
        coordinator?.install(from: self)
        // TabView 的 controller 可能晚一拍挂上 responder 链，下一 runloop 再试一次
        DispatchQueue.main.async { [weak self] in
            guard let self, self.window != nil else { return }
            self.coordinator?.install(from: self)
        }
    }
}

/// ReadingReaderHost 里的电子书（搜索结果、系列页等）：直接用阅的阅读器
struct YUEBridgeReader: View {
    let readBook: ReadBook
    let chapter: Int?
    @Environment(\.dismiss) private var dismiss
    @State private var book: YUEBook?

    var body: some View {
        Group {
            if let book {
                YUEBookReader(book: book)
            } else {
                Color(.systemBackground).ignoresSafeArea()
            }
        }
        .environmentObject(YUEBridge.library)
        .environmentObject(YUEBridge.stats)
        .dynamicTypeSize(.large)   // 二级呈现（阅读器）字号锁定
        .task {
            guard book == nil else { return }
            if let b = YUEBridge.book(for: readBook, chapter: chapter) { book = b } else { dismiss() }
        }
    }
}
