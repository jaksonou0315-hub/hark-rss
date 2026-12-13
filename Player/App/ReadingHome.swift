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

/// 页面顶部：影视 / 音乐 / 阅读
struct ReadingSwitcher: View {
    var onVideo: () -> Void
    var onMusic: () -> Void
    var body: some View {
        HStack(spacing: 2) {
            seg("影视", "movieclapper", on: false, onVideo)
            Rectangle().fill(.white.opacity(0.25)).frame(width: 0.7, height: 18)
            seg("音乐", "music.note", on: false, onMusic)
            seg("阅读", "book", on: true) {}
        }
        .padding(4)
        .glass(in: Capsule())
    }
    private func seg(_ t: String, _ icon: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 5) { Image(systemName: icon); Text(t) }
                .font(.subheadline.weight(on ? .semibold : .regular))
                .padding(.horizontal, 11).frame(height: 34)
                .background { if on { Capsule().fill(.white.opacity(0.28)) } }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .foregroundStyle(.white.opacity(on ? 1 : 0.85))
    }
}

struct ReadingHomeView: View {
    @ObservedObject private var store = ReadingStore.shared
    @AppStorage("reading.tab") private var tab = 0
    @State private var open: ReadOpen?
    @State private var series: ReadBook?
    @State private var moreRecent = false
    @Environment(\.dismiss) private var dismiss

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var heroSwap: AnyTransition {
        reduceMotion ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(x: 28)), removal: .opacity.combined(with: .offset(x: -28)))
    }
    /// 1.23.248 漫画拆成单独分类，这里只剩电子书
    private var kind: ReadKind { .ebook }
    /// 1.23.229 电子书首页亮色（浅紫→白），漫画不动
    private var light: Bool { kind == .ebook }
    private var fg: Color { light ? Color(white: 0.08) : .white }
    private var sub: Color { light ? Color(white: 0.45) : .white.opacity(0.6) }
    private let cols = Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: 3)

    @ObservedObject private var imp = ReadImport.shared
    @State private var showImport = false
    @State private var showAdd = false
    private var statusLine: String? {
        if let s = store.status, store.statusKind == nil || store.statusKind == kind { return s }
        let a = imp.items.filter { $0.kind == kind && $0.stage.active }.count
        if a > 0 { return "正在补全资料 \(a) 本" }
        let f = imp.items.filter { $0.kind == kind && $0.stage == .failed }.count
        if f > 0 { return "\(f) 项扫描失败" }
        return nil
    }

    var body: some View {
        ZStack(alignment: .top) {
            if light { Color.white.ignoresSafeArea() } else { TimeMeshBackground() }   // 1.23.249 「阅」白底
            Color.clear.frame(width: 0, height: 0).readDeleteDialogs()
            ScrollViewReader { proxy in
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    if let s = statusLine {
                        // 1.23.216 点进去看扫描详情
                        Button { showImport = true } label: {
                            HStack(spacing: 8) {
                                if store.status != nil || imp.activeCount > 0 { ProgressView().controlSize(.small) }
                                else { Image(systemName: "exclamationmark.circle.fill").foregroundStyle(.red) }
                                Text(s).font(.footnote).lineLimit(1)
                                Image(systemName: "chevron.right").font(.caption2).opacity(0.6)
                            }
                            .padding(.horizontal, 14).frame(height: 36).glass(in: Capsule(), interactive: true)
                        }
                        .buttonStyle(.plain)
                        .padding(.horizontal, 16)
                    }
                    let all = store.list(kind)
                    if all.isEmpty {
                        empty
                    } else if light {
                        // 1.23.249 「阅」：当前阅读 / 阅读目标 / 书库 6 本 → 显示更多
                        YueHomeContent(all: all, open: { b, resume in if resume { tapBook(b, resume: true) } else { openCard(b) } },
                                       menu: { b in AnyView(bookMenu(b)) })
                    } else {
                        continueSection
                        recentSection(all) { withAnimation { proxy.scrollTo("all", anchor: .top) } }
                        allSection(all).id("all")
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 120)
            }
            .scrollIndicators(.hidden)
            }
            .refreshable { store.rescanAll(kind) }      // 1.23.190 下拉 = 重新扫描阅读库（右上角菜单去掉了）
            .sheet(isPresented: $showImport) { ReadingImportSheet().presentationDetents([.medium, .large]) }
            .sheet(isPresented: $showAdd) { ReadingAddSheet(kind: kind) }
            .hideTopEdge()
        }
        .foregroundStyle(fg)
        .modifier(EbookLightScheme(on: light))
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $series) { b in ReadingSeriesView(bookId: b.id) }
        .navigationDestination(isPresented: $moreRecent) { ReadingRecentGrid(kind: kind) }
        .fullScreenCover(item: $open) { o in ReadingReaderHost(open: o) }
        .onAppear { ReadingNav.fromReading = true }
        .task(id: store.books.count) {
            // 1.23.193 漫画在线补全（Bangumi）：后台排队、限速，不挡界面
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            ReadingMeta.shared.autoFill(store.list(.comic))
        }
    }

    // MARK: header

    /// 1.23.190 右上角的 影视 / 音乐 / 阅读 切换和 ⋯ 菜单去掉：返回用左滑；管理文件夹在 文件源 › 阅读；重扫用下拉
    private var header: some View {
        HStack(alignment: .center) {
            if light {
                // 1.23.229 电子书：大标题 + 「N 本 · M 本在读」
                VStack(alignment: .leading, spacing: 4) {
                    Text("主页").font(.system(size: 34, weight: .bold))
                }
            } else {
                Text("阅读").font(.system(size: 40, weight: .bold))
            }
            Spacer(minLength: 8)
            // 1.23.218 添加到阅读（文件夹来源 / 从「文件」导入）
            Button { showAdd = true } label: {
                Image(systemName: "plus").font(.headline).frame(width: 40, height: 40).contentShape(Circle())
            }
            .buttonStyle(.plain)
            .glass(in: Circle(), interactive: true)
        }
        .padding(.horizontal, 16)
    }

    /// 1.23.190 漫画 / 电子书 胶囊：细长（矮一点、每段更宽）
    private var tabs: some View {
        HStack(spacing: 12) {
            HStack(spacing: 2) {
                ForEach(ReadKind.allCases) { k in
                    let on = kind == k
                    Button { tab = k == .comic ? 0 : 1 } label: {
                        Text(k.title).font(.subheadline.weight(on ? .semibold : .regular))
                            .frame(width: 124, height: 28)
                            .background { if on { Capsule().fill(.white.opacity(light ? 0.9 : 0.3)) } }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(fg.opacity(on ? 1 : 0.7))
                }
            }
            .padding(3)
            .glass(in: Capsule())
            Spacer()
        }
        .padding(.horizontal, 16)
    }

    private var empty: some View {
        VStack(spacing: 12) {
            Image(systemName: kind == .comic ? "book.pages" : "books.vertical").font(.system(size: 46)).foregroundStyle(fg.opacity(0.8))
            Text(kind == .comic ? "还没有漫画" : "还没有电子书").font(.headline)
            Text(kind == .comic
                 ? "到「文件源」里长按放漫画的文件夹，选「添加到阅读库」→「漫画」。支持 CBZ / ZIP、PDF 和图片文件夹。"
                 : "到「文件源」里长按放电子书的文件夹，选「添加到阅读库」→「电子书」。支持 EPUB、PDF 和 TXT。")
                .font(.footnote).foregroundStyle(sub).multilineTextAlignment(.center)
        }
        .padding(24)
        .frame(maxWidth: .infinity)
        .glassCard(22)
        .padding(.horizontal, 16)
        .padding(.top, 30)
    }

    // MARK: sections

    @ViewBuilder private var continueSection: some View {
        let list = Array(store.continueList(kind).prefix(kind == .comic ? 13 : 3))
        if kind == .comic {
            // 1.23.194 漫画首页顶部：手动左右滑的轮播（不自动转），下面「最近在追」
            let items: [(ReadBook, ReadProgress?)] = list.isEmpty
                ? store.list(.comic).sorted { $0.added > $1.added }.prefix(6).map { ($0, nil) }
                : list.prefix(8).map { ($0.0, Optional($0.1)) }
            if !items.isEmpty { ComicCarousel(items: items) { tapBook($0, resume: true) } }
            if !list.isEmpty { recentReadRow(list) }
        } else {
            // 1.23.229 电子书：波浪顶边横幅（在读的书，没有就最近添加），手动左右滑
            let full = store.continueList(.ebook)
            let banner: [ReadBook] = full.isEmpty ? Array(store.list(.ebook).sorted { $0.added > $1.added }.prefix(6)) : full.prefix(8).map { $0.0 }
            if !banner.isEmpty { EbookWaveBanner(books: banner) { tapBook($0, resume: true) } }
            if let first = list.first {
                VStack(alignment: .leading, spacing: 12) {
                    lightHeader("继续阅读") { moreRecent = true }
                    Button { tapBook(first.0, resume: true) } label: { ebookContinueCard(first.0, first.1) }
                        .buttonStyle(.plain)
                        .lockedContextMenu { bookMenu(first.0) }
                }
            }
        }
    }

    static let violet = Color(red: 0.45, green: 0.38, blue: 0.92)

    private func lightHeader(_ t: String, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack {
                Text(t).font(.title2.bold())
                Spacer()
                Image(systemName: "chevron.right").font(.headline).foregroundStyle(sub)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }

    private func ebookContinueCard(_ b: ReadBook, _ p: ReadProgress) -> some View {
        let pct = min(1, max(0, p.percent))
        return HStack(spacing: 16) {
            ReadingCoverView(book: b).frame(width: 72, height: 104).clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
            VStack(alignment: .leading, spacing: 10) {
                Text(ReadingMeta.displayTitle(b)).font(.title3.weight(.medium)).lineLimit(1)
                Text(Self.progressText(b, p)).font(.subheadline).foregroundStyle(sub).lineLimit(1)
                Capsule().fill(Color.black.opacity(0.08)).frame(height: 4)
                    .overlay(alignment: .leading) {
                        GeometryReader { g in Capsule().fill(Self.violet.opacity(0.75)).frame(width: max(4, g.size.width * pct)) }
                    }
            }
            Image(systemName: "play.fill").font(.title3).foregroundStyle(Self.violet)
                .frame(width: 52, height: 52)
                .background(Circle().fill(Self.violet.opacity(0.12)))
        }
        .padding(16)
        .background(RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.white.opacity(0.82)))
        .shadow(color: Self.violet.opacity(0.10), radius: 16, x: 0, y: 6)
        .padding(.horizontal, 16)
        .contentShape(Rectangle())
    }

    private func continueCard(_ b: ReadBook, _ p: ReadProgress) -> some View {
        HStack(spacing: 14) {
            ReadingCoverView(book: b).frame(width: 64, height: 84).clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            VStack(alignment: .leading, spacing: 8) {
                Text(b.title).font(.title3.weight(.semibold)).lineLimit(1)
                Text(Self.progressText(b, p)).font(.subheadline).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                ProgressView(value: min(1, max(0, p.percent))).tint(.white)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .glassCard(22)
        .padding(.horizontal, 16)
        .contentShape(Rectangle())
    }

    static let gold = Color(red: 0.851, green: 0.639, blue: 0.227)     // #D9A33A

    private func comicHero(_ b: ReadBook, _ p: ReadProgress) -> some View {
        let pct = min(1, max(0, p.percent))
        return VStack(alignment: .leading, spacing: 22) {
            Button { tapBook(b, resume: true) } label: {
                HStack(alignment: .center, spacing: 16) {
                    ComicHeroCards(book: b)
                    VStack(alignment: .leading, spacing: 10) {
                        Text(b.title).font(.system(size: 26, weight: .bold)).lineLimit(2).minimumScaleFactor(0.7)
                        Text(Self.progressText(b, p)).font(.headline.weight(.semibold)).foregroundStyle(Self.gold).lineLimit(1)
                        GoldProgress(pct: pct).padding(.top, 4)
                    }
                    .frame(maxWidth: .infinity, alignment: .leading)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .lockedContextMenu { bookMenu(b) }
            Button { tapBook(b, resume: true) } label: {
                HStack(spacing: 10) {
                    Image(systemName: "play.fill").font(.headline)
                    Text("继续阅读").font(.title3.weight(.bold))
                }
                .foregroundStyle(Color(white: 0.1))
                .frame(maxWidth: .infinity).frame(height: 56)
                .background(Capsule().fill(Self.gold))
                .shadow(color: Self.gold.opacity(0.35), radius: 14, x: 0, y: 6)
                .contentShape(Capsule())
            }
            .buttonStyle(GoldPressStyle())
        }
        .padding(.horizontal, 20)
    }

    /// 1.23.190 漫画：其余在读的，横排
    private func recentReadRow(_ list: [(ReadBook, ReadProgress)]) -> some View {
        VStack(alignment: .leading, spacing: 12) {
            HStack {
                Text("最近在追").font(.title3.bold())
                Spacer()
                Button { moreRecent = true } label: {
                    HStack(spacing: 2) { Text("更多"); Image(systemName: "chevron.right").font(.footnote.weight(.semibold)) }
                        .font(.subheadline).foregroundStyle(.white.opacity(0.7))
                }.buttonStyle(.plain)
            }.padding(.horizontal, 16)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(list, id: \.0.id) { item in
                        Button { tapBook(item.0, resume: true) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                ReadingCoverView(book: item.0).frame(width: 112, height: 150)
                                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                                    .overlay(alignment: .bottom) {
                                        Capsule().fill(.white.opacity(0.2)).frame(height: 3)
                                            .overlay(alignment: .leading) {
                                                GeometryReader { g in Capsule().fill(Self.gold).frame(width: max(4, g.size.width * min(1, max(0, item.1.percent)))) }
                                            }
                                            .padding(.horizontal, 8).padding(.bottom, 6)
                                    }
                                Text(item.0.title).font(.subheadline).lineLimit(1).frame(width: 112, alignment: .leading)
                                Text(Self.progressText(item.0, item.1)).font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(1).frame(width: 112, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                        .lockedContextMenu { bookMenu(item.0) }
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
        }
    }

    static func progressText(_ b: ReadBook, _ p: ReadProgress) -> String {
        if b.kind == .comic {
            var parts: [String] = []
            if b.isSeries, b.chapters.indices.contains(p.chapterIndex(in: b)) { parts.append(ReadName.label(b.chapters[p.chapterIndex(in: b)].title, series: b.title)) }
            if p.pages > 0 { parts.append("第\(p.page + 1)/\(p.pages)页") }
            return parts.isEmpty ? "\(Int(p.percent * 100))%" : parts.joined(separator: " · ")
        }
        return "已读 \(Int((p.percent * 100).rounded()))%"
    }

    @ViewBuilder private func recentSection(_ all: [ReadBook], toAll: @escaping () -> Void) -> some View {
        if light { ebookRecent(all, toAll: toAll) } else { recentSectionDark(all) }
    }

    /// 1.23.229 电子书「最近添加 ›」：2:3 大圆角封面带白边，横滑；箭头到全部书架
    private func ebookRecent(_ all: [ReadBook], toAll: @escaping () -> Void) -> some View {
        let recent = Array(all.sorted { $0.added > $1.added }.prefix(12))
        return VStack(alignment: .leading, spacing: 12) {
            lightHeader("最近添加", toAll)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(recent) { b in
                        Button { openCard(b) } label: {
                            VStack(alignment: .leading, spacing: 8) {
                                ReadingCoverView(book: b).frame(width: 128, height: 192)
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                    .padding(6)
                                    .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(.white.opacity(0.9)))
                                    .shadow(color: Self.violet.opacity(0.12), radius: 10, x: 0, y: 4)
                                Text(ReadingMeta.displayTitle(b)).font(.headline.weight(.medium)).lineLimit(1).frame(width: 140, alignment: .leading)
                                    .padding(.leading, 4)
                            }
                        }
                        .buttonStyle(.plain)
                        .lockedContextMenu { bookMenu(b) }
                    }
                }
                .padding(.horizontal, 16).padding(.vertical, 6)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func recentSectionDark(_ all: [ReadBook]) -> some View {
        let recent = Array(all.sorted { $0.added > $1.added }.prefix(12))
        return VStack(alignment: .leading, spacing: 12) {
            Text("最近添加").font(.title3.bold()).padding(.horizontal, 16)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(recent) { b in
                        Button { openCard(b) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                ReadingCoverView(book: b).frame(width: 112, height: 150)
                                    .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                Text(b.title).font(.subheadline).lineLimit(1).frame(width: 112, alignment: .leading)
                            }
                        }
                        .buttonStyle(.plain)
                        .lockedContextMenu { bookMenu(b) }
                    }
                }
                .padding(.horizontal, 16)
            }
            .scrollIndicators(.hidden)
        }
    }

    private func allSection(_ all: [ReadBook]) -> some View {
        let sorted = all.sorted { ReadExt.natural($0.title, $1.title) }
        return VStack(alignment: .leading, spacing: 12) {
            Text(kind == .comic ? "全部漫画" : "全部电子书").font(.title3.bold()).padding(.horizontal, 16)
            LazyVGrid(columns: cols, spacing: 16) {
                ForEach(sorted) { b in
                    Button { openCard(b) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            // 1.23.194 固定 2:3 海报框，封面 fill + 裁切
                            Color.clear.aspectRatio(2.0 / 3.0, contentMode: .fit)
                                .overlay { ReadingCoverView(book: b) }
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(alignment: .topTrailing) { ReadShelfBadge(book: b, unread: store.unread(b)) }
                            Text(ReadingMeta.displayTitle(b)).font(.subheadline).lineLimit(2)
                            if let a = b.author { Text(a).font(.caption).foregroundStyle(sub).lineLimit(1) }
                            if b.isSeries {
                                Text("\(b.chapters.count) \(ReadName.isVolume(b.chapters[0].title) ? "卷" : "话")")
                                    .font(.caption).foregroundStyle(sub).lineLimit(1)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                    .lockedContextMenu { bookMenu(b) }
                }
            }
            .padding(.horizontal, 16)
        }
    }

    @ViewBuilder private func bookMenu(_ b: ReadBook) -> some View {
        Section {
            Button { tapBook(b, resume: true) } label: { Label("继续阅读", systemImage: "book") }
            if b.kind == .comic { Button { series = b } label: { Label(b.isSeries ? "卷与章节 · 详细信息" : "详细信息", systemImage: "info.circle") } }
            Button { store.clearProgress(b.id); open = ReadOpen(book: b, chapter: 0) } label: { Label("从头阅读", systemImage: "arrow.counterclockwise") }
        }
        Section {
            Button { store.markFinished(b) } label: { Label("标为已读完", systemImage: "checkmark.circle") }
            Button { store.clearProgress(b.id) } label: { Label("清除阅读进度", systemImage: "eraser") }
        }
        Section {
            Button(role: .destructive) { store.removeBook(b) } label: { Label("从阅读库移除", systemImage: "trash") }
            if b.sourceId != ReadImported.sid || b.chapters.contains(where: { ($0.sid ?? b.sourceId) != ReadImported.sid }) {
                Button(role: .destructive) { ReadDeleteCenter.shared.request(b) } label: { Label("删除源文件（网盘上也删）…", systemImage: "trash.slash") }
            }
        }
    }

    private func tapBook(_ b: ReadBook, resume: Bool) {
        if b.isSeries, store.prog(b.id) == nil { series = b; return }
        open = ReadOpen(book: b, chapter: nil)
    }
    /// 1.23.193 书架卡片：漫画系列进详情页（卷与章节 / 详细信息），单本直接读
    private func openCard(_ b: ReadBook) {
        if b.isSeries { series = b; return }   // 1.23.203 电子书分卷也进详情页
        open = ReadOpen(book: b, chapter: nil)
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
                Rectangle().fill(.clear).glassCard(16)
                if book.format == .txt || book.format == .epub {
                    Text(book.title).font(.footnote.weight(.semibold)).multilineTextAlignment(.center).lineLimit(4)
                        .foregroundStyle(.white.opacity(0.9)).padding(10)
                } else {
                    Image(systemName: "photo.on.rectangle").font(.title2).foregroundStyle(.white.opacity(0.6))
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
            ReadingEbookReader(book: ReadVolume.ebook(open.book, open.chapter))
        }
    }
}

/// 阅读库文件夹管理
struct ReadingFoldersView: View {
    @ObservedObject private var store = ReadingStore.shared
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List {
                Group {
                    if store.folders.isEmpty {
                        Text("还没有添加文件夹。到「文件源」里长按文件夹，选「添加到阅读库」。").font(.footnote).foregroundStyle(.secondary)
                    }
                    ForEach(store.folders) { f in
                        HStack(spacing: 12) {
                            Image(systemName: f.kind.icon).frame(width: 28)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(f.name).lineLimit(1)
                                Text("\(f.sourceName) · \(f.kind.title) · \(store.books.filter { $0.folderId == f.id }.count) 本").font(.caption).foregroundStyle(.secondary)
                            }
                            Spacer()
                        }
                        .swipeActions {
                            Button(role: .destructive) { store.remove(f) } label: { Label("移除", systemImage: "trash") }
                            Button { store.enqueue(f) } label: { Label("扫描", systemImage: "arrow.clockwise") }.tint(.blue)
                        }
                    }
                }
                .glassRows()
            }
            .scrollContentBackground(.hidden).hideTopEdge()
            .background { TimeMeshBackground() }
            .navigationTitle("阅读文件夹")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } }
            }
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
    }
}

/// 1.23.190 深色点阵（继续阅读大封面后面那张卡）
struct ReadDots: View {
    var body: some View {
        Canvas { ctx, size in
            let step: CGFloat = 7
            var y: CGFloat = 4
            while y < size.height {
                var x: CGFloat = 4
                while x < size.width {
                    ctx.fill(Path(ellipseIn: CGRect(x: x, y: y, width: 1.6, height: 1.6)), with: .color(.white.opacity(0.22)))
                    x += step
                }
                y += step
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - 1.23.191 继续阅读大卡动画（只动 transform / opacity；无计时器；尊重「减弱动态效果」）

/// 封面 + 后面的点阵卡：出现时点阵卡从封面后面扇出，封面从正放轻轻浮起落到 -6°
struct ComicHeroCards: View {
    let book: ReadBook
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        let r = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let on = shown || reduceMotion
        ZStack {
            r.fill(Color(white: 0.09))
                .overlay(ReadDots().clipShape(r))
                .overlay(r.strokeBorder(.white.opacity(0.14), lineWidth: 0.6))
                .frame(width: 136, height: 190)
                .drawingGroup()
                .shadow(color: .black.opacity(0.4), radius: 10, x: 0, y: 6)
                .rotationEffect(.degrees(on ? 5 : -6))
                .offset(x: on ? 20 : 0, y: on ? -10 : 0)
                .opacity(on ? 1 : 0)
            ReadingCoverView(book: book)
                .frame(width: 136, height: 190)
                .clipShape(r)
                .overlay(r.strokeBorder(.white.opacity(0.18), lineWidth: 0.6))
                .compositingGroup()
                .shadow(color: .black.opacity(0.5), radius: 14, x: 0, y: 10)
                .rotationEffect(.degrees(on ? -6 : 0))
                .offset(y: on ? 0 : 8)
                .scaleEffect(on ? 1 : 0.97)
        }
        .frame(width: 176, height: 226)
        .onAppear {
            guard !reduceMotion, !shown else { return }
            withAnimation(.spring(response: 0.5, dampingFraction: 0.8).delay(0.05)) { shown = true }
        }
    }
}

/// 金色细进度条：出现时从 0 填到当前进度（scaleEffect，不改布局）
struct GoldProgress: View {
    let pct: Double
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @State private var shown = false

    var body: some View {
        let v = (shown || reduceMotion) ? max(0.02, pct) : 0.0001
        Capsule().fill(.white.opacity(0.18)).frame(height: 4)
            .overlay {
                Capsule().fill(ReadingHomeView.gold)
                    .scaleEffect(x: v, y: 1, anchor: .leading)
            }
            .clipShape(Capsule())
            .onAppear {
                guard !reduceMotion, !shown else { return }
                withAnimation(.spring(response: 0.7, dampingFraction: 0.9).delay(0.15)) { shown = true }
            }
            .animation(reduceMotion ? nil : .spring(response: 0.6, dampingFraction: 0.9), value: pct)
    }
}

/// 按下缩到 0.97
struct GoldPressStyle: ButtonStyle {
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    func makeBody(configuration: Configuration) -> some View {
        configuration.label
            .scaleEffect(configuration.isPressed && !reduceMotion ? 0.97 : 1)
            .opacity(configuration.isPressed && reduceMotion ? 0.85 : 1)
            .animation(.spring(response: 0.3, dampingFraction: 0.7), value: configuration.isPressed)
    }
}


// MARK: - 1.23.194 漫画首页轮播（只能手动滑，不自动转）

struct ComicCarousel: View {
    let items: [(ReadBook, ReadProgress?)]
    let onOpen: (ReadBook) -> Void
    @State private var idx = 0
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private let gold = ReadingHomeView.gold

    var body: some View {
        TabView(selection: $idx) {
            ForEach(items.indices, id: \.self) { i in page(i).tag(i) }
        }
        .tabViewStyle(.page(indexDisplayMode: .never))
        .frame(height: 250)
    }

    private func page(_ i: Int) -> some View {
        let b = items[i].0, p = items[i].1
        let r = RoundedRectangle(cornerRadius: 14, style: .continuous)
        let meta = ReadingMeta.shared.meta(b.id)
        let summary = [meta?.summary, meta?.ci?.summary].compactMap { $0 }.first { !$0.isEmpty }
            ?? (p.map { ReadingHomeView.progressText(b, $0) } ?? "\(b.chapters.count) \(ReadName.isVolume(b.chapters[0].title) ? "卷" : "话")")
        let tag = p == nil ? "新加入" : (p!.percent >= 0.999 ? "已读完" : "在读 \(Int(min(1, max(0, p!.percent)) * 100))%")
        return HStack(alignment: .center, spacing: 16) {
            ZStack {
                if items.count > 1 {
                    ReadingCoverView(book: items[(i + 1) % items.count].0)
                        .frame(width: 120, height: 180).clipShape(r)
                        .brightness(-0.25)
                        .rotationEffect(.degrees(7)).offset(x: 28, y: -8)
                }
                ReadingCoverView(book: b)
                    .frame(width: 128, height: 192).clipShape(r)
                    .overlay(r.strokeBorder(.white.opacity(0.18), lineWidth: 0.6))
                    .compositingGroup()
                    .shadow(color: .black.opacity(0.5), radius: 14, x: 0, y: 10)
                    .rotationEffect(.degrees(-5))
            }
            .frame(width: 170, height: 236)
            .contentShape(Rectangle())
            .onTapGesture {
                // 1.23.195 点封面 = 换到下一本（后面露出的那张），打开用「▶ 继续阅读」
                guard items.count > 1 else { return }
                withAnimation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.45, dampingFraction: 0.86)) { idx = (i + 1) % items.count }
            }
            VStack(alignment: .leading, spacing: 8) {
                Text(tag).font(.caption2.weight(.bold)).foregroundStyle(gold)
                    .padding(.horizontal, 8).padding(.vertical, 3)
                    .background(Capsule().fill(gold.opacity(0.18)))
                Text(ReadingMeta.displayTitle(b)).font(.system(size: 24, weight: .bold)).lineLimit(2).minimumScaleFactor(0.7)
                Text(summary).font(.footnote).foregroundStyle(.white.opacity(0.72)).lineLimit(2)
                HStack(spacing: 4) {
                    ForEach(items.indices, id: \.self) { j in
                        Capsule().fill(j == idx ? gold : .white.opacity(0.3)).frame(width: j == idx ? 16 : 6, height: 3)
                    }
                }
                .animation(reduceMotion ? nil : .spring(response: 0.35, dampingFraction: 0.85), value: idx)
                .padding(.vertical, 2)
                Button { onOpen(b) } label: {
                    HStack(spacing: 6) { Image(systemName: "play.fill").font(.caption); Text("继续阅读").font(.subheadline.weight(.bold)) }
                        .foregroundStyle(Color(white: 0.1))
                        .padding(.horizontal, 16).frame(height: 36)
                        .background(Capsule().fill(gold))
                        .contentShape(Capsule())
                }
                .buttonStyle(GoldPressStyle())
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 20)
    }
}

/// 1.23.194「最近在追 › 更多」
struct ReadingRecentGrid: View {
    let kind: ReadKind
    @ObservedObject private var store = ReadingStore.shared
    @State private var open: ReadOpen?
    private let cols = Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: 3)
    var body: some View {
        ZStack {
            TimeMeshBackground()
            ScrollView {
                LazyVGrid(columns: cols, spacing: 16) {
                    ForEach(store.continueList(kind), id: \.0.id) { item in
                        Button { open = ReadOpen(book: item.0, chapter: nil) } label: {
                            VStack(alignment: .leading, spacing: 6) {
                                Color.clear.aspectRatio(2.0 / 3.0, contentMode: .fit)
                                    .overlay { ReadingCoverView(book: item.0) }
                                    .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                                Text(ReadingMeta.displayTitle(item.0)).font(.subheadline).lineLimit(2)
                                Text(ReadingHomeView.progressText(item.0, item.1)).font(.caption).foregroundStyle(.white.opacity(0.6)).lineLimit(1)
                            }
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
            }
            .hideTopEdge()
        }
        .foregroundStyle(.white)
        .navigationTitle(kind == .ebook ? "在读" : "最近在追")
        .fullScreenCover(item: $open) { o in ReadingReaderHost(open: o) }
    }
}

// MARK: - 1.23.229 电子书首页亮色

struct EbookLightBackground: View {
    var body: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 0.86, green: 0.85, blue: 0.98), Color(red: 0.95, green: 0.94, blue: 0.99), .white],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Color(red: 0.80, green: 0.78, blue: 0.98).opacity(0.55), .clear],
                           center: UnitPoint(x: 0.9, y: 0.22), startRadius: 10, endRadius: 260)
        }
        .ignoresSafeArea()
    }
}

struct EbookLightScheme: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.environment(\.colorScheme, .light) } else { content }
    }
}

/// 左低右高的弧形顶边 + 大圆角
struct WaveTopShape: Shape {
    func path(in rect: CGRect) -> Path {
        let w = rect.width, h = rect.height, r: CGFloat = 28, yl = min(56, h * 0.2)
        var p = Path()
        p.move(to: CGPoint(x: 0, y: yl + r))
        p.addQuadCurve(to: CGPoint(x: r, y: yl), control: CGPoint(x: 0, y: yl))
        p.addCurve(to: CGPoint(x: w - r * 1.6, y: 0), control1: CGPoint(x: w * 0.38, y: yl), control2: CGPoint(x: w * 0.5, y: 0))
        p.addQuadCurve(to: CGPoint(x: w, y: r * 1.4), control: CGPoint(x: w, y: 0))
        p.addLine(to: CGPoint(x: w, y: h - r))
        p.addQuadCurve(to: CGPoint(x: w - r, y: h), control: CGPoint(x: w, y: h))
        p.addLine(to: CGPoint(x: r, y: h))
        p.addQuadCurve(to: CGPoint(x: 0, y: h - r), control: CGPoint(x: 0, y: h))
        p.closeSubpath()
        return p
    }
}

/// 在读的书封面铺满、轻度虚化；左下白色书名，底部小圆点；手动滑，点开书
struct EbookWaveBanner: View {
    let books: [ReadBook]
    let onOpen: (ReadBook) -> Void
    @State private var idx = 0

    var body: some View {
        ZStack(alignment: .bottom) {
            TabView(selection: $idx) {
                ForEach(books.indices, id: \.self) { i in
                    Button { onOpen(books[i]) } label: { page(books[i]) }
                        .buttonStyle(.plain)
                        .tag(i)
                }
            }
            .tabViewStyle(.page(indexDisplayMode: .never))
            if books.count > 1 {
                HStack(spacing: 6) {
                    ForEach(books.indices, id: \.self) { j in
                        Circle().fill(.white.opacity(j == idx ? 0.95 : 0.45)).frame(width: 6, height: 6)
                    }
                }
                .padding(.bottom, 12)
                .allowsHitTesting(false)
            }
        }
        .frame(height: 260)
        .clipShape(WaveTopShape())
        .shadow(color: ReadingHomeView.violet.opacity(0.12), radius: 18, x: 0, y: 8)
        .padding(.horizontal, 16)
    }

    private func page(_ b: ReadBook) -> some View {
        ZStack(alignment: .bottomLeading) {
            ReadingCoverView(book: b)
                .scaleEffect(1.15)
                .blur(radius: 5)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            LinearGradient(colors: [.clear, .black.opacity(0.35)], startPoint: .center, endPoint: .bottom)
            Text(ReadingMeta.displayTitle(b)).font(.title2.weight(.semibold)).foregroundStyle(.white).lineLimit(1)
                .shadow(color: .black.opacity(0.3), radius: 4)
                .padding(.leading, 22).padding(.bottom, 30).padding(.trailing, 60)
        }
        .contentShape(Rectangle())
    }
}
