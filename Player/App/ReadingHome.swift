import SwiftUI
import UIKit

// MARK: - 阅读首页（媒体库右上角 → 阅读）1.23.185
// 只观察 ReadingStore，不观察 LibraryStore / MusicStore；背景直接用 TimeMeshBackground（VideoBackdrop 会观察片库）。

enum ReadingRoute: Hashable { case home, comic }     // 1.23.248 home = 电子书；comic = 漫画（1.23.250 起是墨与纸 MYZComicChannel）

extension Notification.Name {
    /// 阅读页顶部切换器点「音乐」：媒体库导航栈换成音乐页
    static let readingOpenMusic = Notification.Name("reading.openMusic")
}

enum ReadingNav {
    /// 从阅读页回到媒体库首页时不重排首页（阅读走单独的通道，进出不触发影视刷新）
    @MainActor static var fromReading = false
}

struct ReadOpen: Identifiable, Hashable {
    var book: ReadBook
    var chapter: Int?
    var id: String { book.id + "|\(chapter ?? -1)" }
}

/// 881 死代码删除：原 ReadingHomeView 整页全仓无挂载（grep 无 ReadingHomeView( 实例化，
/// 阅读入口实际走 ReadingChannel790），页面本体删除；仅保留仍被引用的静态色与进度文案
/// （ReadingSeries 在用）；其专属子页/组件一并删除（见下），改成不可实例化的命名空间。
// 一并删除的级联死代码（全仓 grep 均无外部引用）：ReadingSwitcher、ReadingFoldersView、
// ReadDots、ComicHeroCards、GoldProgress、GoldPressStyle、ComicCarousel、ReadingRecentGrid、
// EbookLightScheme、EbookGridCell、EbookFilterCapsule、EbookPageHeader、
// EbookShelfManageView、EbookRecentAllView、EbookBookDetailView。
enum ReadingHomeView {
    static let amber = Color(red: 0.85, green: 0.52, blue: 0.18)
    static let gold = Color(red: 0.851, green: 0.639, blue: 0.227)     // #D9A33A

    static func progressText(_ b: ReadBook, _ p: ReadProgress) -> String {
        if b.kind == .comic {
            var parts: [String] = []
            if b.isSeries, b.chapters.indices.contains(p.chapterIndex(in: b)) { parts.append(ReadName.label(b.chapters[p.chapterIndex(in: b)].title, series: b.title)) }
            if p.pages > 0 { parts.append("第\(p.page + 1)/\(p.pages)页") }
            return parts.isEmpty ? "\(Int(p.percent * 100))%" : parts.joined(separator: " · ")
        }
        return "已读 \(Int((p.percent * 100).rounded()))%"
    }
}

/// 封面：阅读自己的封面缓存
struct ReadingCoverView: View {
    let book: ReadBook
    @State private var img: UIImage?
    var body: some View {
        ZStack {
            if let img {
                Image(uiImage: img).resizable().scaledToFill()
            } else {
                // 809 无封面占位原透明玻璃+白字，在白底全局搜索/浅纸面上白压白；
                // 改暖瓷砖底+ink字，深底页上作浅色占位封面同样可读
                Rectangle().fill(Color(red: 0.937, green: 0.886, blue: 0.812))
                if book.format == .txt || book.format == .epub {
                    Text(book.title).font(.footnote.weight(.semibold)).multilineTextAlignment(.center).lineLimit(4)
                        .foregroundStyle(Color(red: 0.165, green: 0.122, blue: 0.09)).padding(10)
                } else {
                    Image(systemName: "photo.on.rectangle").font(.title2)
                        .foregroundStyle(Color(red: 0.55, green: 0.45, blue: 0.36))
                }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .clipped()
        .onReceive(NotificationCenter.default.publisher(for: ReadingCovers.ready)) { n in
            if (n.object as? String) == book.id, let c = ReadingCovers.cached(book.id) { img = c }
        }
        .task(id: book.id) {
            // 1.23.214 漫画系列：Bangumi / 在线封面优先（扫描出来的可能是白页 / 内页）
            if book.kind == .comic, !book.id.contains("#"), let u = ReadingMeta.shared.meta(book.id)?.cover {
                if let c = ReadingCovers.cached(book.id) { img = c }
                if let i = await BgmImages.load(u, maxPixel: 600) { img = i; return }
            }
            if let c = ReadingCovers.cached(book.id) { img = c; return }
            // 1.23.198 没下载过的 PDF 漫画：先用 Bangumi 封面，不为封面整本下载
            if book.kind == .comic, book.format == .pdf, let c = book.chapters.first, !ReadingFiles.isCached(book.sourceId, c.file),
               let u = ReadingMeta.shared.meta(book.id)?.cover, let i = await BgmImages.load(u, maxPixel: 600) { img = i; return }
            img = await ReadingCovers.load(book)
            // 1.23.193 第一卷出不了封面：用 Bangumi 封面
            if img == nil, book.kind == .comic, let u = ReadingMeta.shared.meta(book.id)?.cover { img = await BgmImages.load(u, maxPixel: 600) }
        }
    }
}

/// 漫画 / 电子书阅读器入口
struct ReadingReaderHost: View {
    let open: ReadOpen
    var body: some View {
        if open.book.kind == .comic {
            MYZBridgeReader(readBook: open.book, chapter: open.chapter)   // 1.23.250 漫画统一用墨与纸阅读器
        } else {
            YUEBridgeReader(readBook: open.book, chapter: open.chapter)   // 1.23.251 电子书统一用「阅」原版阅读器
        }
    }
}

// MARK: - 1.23.189 媒体库搜索里的「漫画」「电子书」分区

enum ReadingSearch {
    /// 书名 / 章节名 / 文件名，支持拼音全拼和首字母（PinyinKey）
    /// 1.23.196 Bangumi 原名 / 中文名 / ComicInfo 系列名也能搜（主线程取，搜索在后台）
    @MainActor static func extraNames(_ books: [ReadBook]) -> [String: [String]] {
        var o: [String: [String]] = [:]
        for b in books {
            guard let m = ReadingMeta.shared.meta(b.id) else { continue }
            let n = [m.name, m.nameCN, m.ci?.series].compactMap { $0 }.filter { !$0.isEmpty }
            if !n.isEmpty { o[b.id] = n }
        }
        return o
    }
    static func match(_ books: [ReadBook], _ q: String, extra: [String: [String]] = [:]) -> [ReadBook] {
        let t = q.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return [] }
        let qq = t.lowercased().filter { $0 != " " }
        let py = !qq.isEmpty && qq.allSatisfy { $0.isASCII && ($0.isLetter) }
        let nq = ReadName.norm(t)
        var out: [ReadBook] = []
        for b in books {
            if Task.isCancelled { break }
            // 1.23.196 繁简互通：两边都转成简体规整后比较（书名 / 显示名 / 章节文件名）
            let nb = [b.title, b.author ?? ""] + (extra[b.id] ?? [])
            if !nq.isEmpty, nb.contains(where: { ReadName.norm($0).contains(nq) })
                || b.chapters.prefix(400).contains(where: { ReadName.norm($0.file.name).contains(nq) }) { out.append(b); continue }
            if b.title.localizedCaseInsensitiveContains(t)
                || b.chapters.prefix(400).contains(where: { $0.file.name.localizedCaseInsensitiveContains(t) }) { out.append(b); continue }
            if py {
                let k = PinyinKey.key(b.title)
                if !k.isEmpty && PinyinKey.match(k, qq) { out.append(b) }
            }
        }
        return out.sorted { ReadExt.natural($0.title, $1.title) }
    }
}

struct ReadingSearchSection: View {
    let kind: ReadKind
    let books: [ReadBook]
    var open: (ReadBook) -> Void
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text(kind.title).font(.title3.bold())
            LazyVGrid(columns: [GridItem(.adaptive(minimum: 104, maximum: 150), spacing: 12, alignment: .top)], spacing: 18) {
                ForEach(books) { b in
                    Button { open(b) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            ReadingCoverView(book: b)
                                .aspectRatio(0.72, contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                .overlay(alignment: .topTrailing) {
                                    Text(b.isSeries ? "\(b.chapters.count)话" : b.format.badge)
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 7).frame(height: 20)
                                        .glass(in: Capsule())
                                        .padding(6)
                                }
                            Text(b.title).font(.subheadline).lineLimit(1)
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        }
        .padding(.horizontal, 16).padding(.bottom, 16)
        .frame(maxWidth: Device.isPad ? 1120 : .infinity)   // 978 全局搜索阅读分区封顶1120居中（同影视结果区 926），手机不变
        .frame(maxWidth: .infinity)
    }
}

// MARK: - 1.23.229 电子书首页亮色

/// 1.23.535 电子书背景换用户代码包奶油风背景图（704×1520，替换 462 奶油图）；
/// 不要扩大变小：不拉伸、不加额外缩放倍率，按原比例 scaledToFill 居中铺满
/// （图比约 0.463，440×956 屏比 0.460 基本不裁，宽屏只裁边不压扁），
/// 图下代码包底色 #f1e9dc 兜底。全部调用点（主页/书架/详情/听书/声音/
/// 目录/笔记/编辑/联网/网页/书内搜索）同步，深棕字与透明清玻璃在内容之下不变。
struct EbookCreamBackground: View {
    var body: some View {
        GeometryReader { g in
            ZStack {
                Color(red: 0.945, green: 0.914, blue: 0.863)
                if let ui = BgImages467.ebook {
                    // 978 iPad 宽屏不按整宽放大原图（同漫画纸 927）：图宽封顶
                    // 高×0.52 居中，两侧奶油兜底+边缘渐隐，图案保持手机同等
                    // 比例；手机竖屏图宽=屏宽不变
                    let w978 = min(g.size.width, g.size.height * 0.52)
                    Image(uiImage: ui)
                        .resizable()
                        .scaledToFill()
                        .frame(width: w978, height: g.size.height)
                        .clipped()
                        .mask {
                            LinearGradient(stops: [.init(color: .clear, location: 0),
                                                   .init(color: .black, location: w978 >= g.size.width ? 0 : 0.06),
                                                   .init(color: .black, location: w978 >= g.size.width ? 1 : 0.94),
                                                   .init(color: .clear, location: 1)],
                                           startPoint: .leading, endPoint: .trailing)
                        }
                }
            }
            .frame(width: g.size.width, height: g.size.height)
        }
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}
