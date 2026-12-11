import SwiftUI
import UIKit

// MARK: - 阅读首页（媒体库右上角 → 阅读）1.23.185
// 只观察 ReadingStore，不观察 LibraryStore / MusicStore；背景直接用 TimeMeshBackground（VideoBackdrop 会观察片库）。

enum ReadingRoute: Hashable { case home }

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
    @Environment(\.dismiss) private var dismiss

    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    private var heroSwap: AnyTransition {
        reduceMotion ? .opacity : .asymmetric(insertion: .opacity.combined(with: .offset(x: 28)), removal: .opacity.combined(with: .offset(x: -28)))
    }
    private var kind: ReadKind { tab == 0 ? .comic : .ebook }
    private let cols = Array(repeating: GridItem(.flexible(), spacing: 14, alignment: .top), count: 3)

    var body: some View {
        ZStack(alignment: .top) {
            TimeMeshBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 22) {
                    header
                    tabs
                    if let s = store.status {
                        HStack(spacing: 8) { ProgressView().controlSize(.small); Text(s).font(.footnote).lineLimit(1) }
                            .padding(.horizontal, 14).frame(height: 36).glass(in: Capsule())
                            .padding(.horizontal, 16)
                    }
                    let all = store.list(kind)
                    if all.isEmpty {
                        empty
                    } else {
                        continueSection
                        recentSection(all)
                        allSection(all)
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 120)
            }
            .scrollIndicators(.hidden)
            .refreshable { store.rescanAll() }      // 1.23.190 下拉 = 重新扫描阅读库（右上角菜单去掉了）
            .hideTopEdge()
        }
        .foregroundStyle(.white)
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $series) { b in ReadingSeriesView(bookId: b.id) }
        .fullScreenCover(item: $open) { o in ReadingReaderHost(open: o) }
        .onAppear { ReadingNav.fromReading = true }
    }

    // MARK: header

    /// 1.23.190 右上角的 影视 / 音乐 / 阅读 切换和 ⋯ 菜单去掉：返回用左滑；管理文件夹在 文件源 › 阅读；重扫用下拉
    private var header: some View {
        HStack(alignment: .center) {
            Text("阅读").font(.system(size: 40, weight: .bold))
            Spacer(minLength: 8)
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
                            .background { if on { Capsule().fill(.white.opacity(0.3)) } }
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain)
                    .foregroundStyle(.white.opacity(on ? 1 : 0.7))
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
            Image(systemName: kind == .comic ? "book.pages" : "books.vertical").font(.system(size: 46)).foregroundStyle(.white.opacity(0.8))
            Text(kind == .comic ? "还没有漫画" : "还没有电子书").font(.headline)
            Text(kind == .comic
                 ? "到「文件源」里长按放漫画的文件夹，选「添加到阅读库」→「漫画」。支持 CBZ / ZIP、PDF 和图片文件夹。"
                 : "到「文件源」里长按放电子书的文件夹，选「添加到阅读库」→「电子书」。支持 EPUB、PDF 和 TXT。")
                .font(.footnote).foregroundStyle(.white.opacity(0.75)).multilineTextAlignment(.center)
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
        if kind == .comic, let first = list.first {
            // 1.23.190 漫画「继续阅读」：大封面（斜放，后面叠一张深色点阵卡）+ 书名 / 章节 / 金色进度 + 金色大按钮
            // 1.23.191 换了一本：卡片淡入淡出 + 轻微横移（只用 opacity / offset）
            ZStack { comicHero(first.0, first.1).id(first.0.id).transition(heroSwap) }
                .animation(reduceMotion ? .easeInOut(duration: 0.2) : .spring(response: 0.5, dampingFraction: 0.85), value: first.0.id)
            if list.count > 1 { recentReadRow(Array(list.dropFirst())) }
        } else if !list.isEmpty {
            VStack(alignment: .leading, spacing: 12) {
                Text("继续阅读").font(.title3.bold()).padding(.horizontal, 16)
                ForEach(list, id: \.0.id) { item in
                    Button { tapBook(item.0, resume: true) } label: { continueCard(item.0, item.1) }
                        .buttonStyle(.plain)
                        .lockedContextMenu { bookMenu(item.0) }
                }
            }
        }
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
            Text("最近阅读").font(.title3.bold()).padding(.horizontal, 16)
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
            if b.isSeries, b.chapters.indices.contains(p.chapter) { parts.append(b.chapters[p.chapter].title) }
            if p.pages > 0 { parts.append("第\(p.page + 1)/\(p.pages)页") }
            return parts.isEmpty ? "\(Int(p.percent * 100))%" : parts.joined(separator: " · ")
        }
        return "已读 \(Int((p.percent * 100).rounded()))%"
    }

    private func recentSection(_ all: [ReadBook]) -> some View {
        let recent = Array(all.sorted { $0.added > $1.added }.prefix(12))
        return VStack(alignment: .leading, spacing: 12) {
            Text("最近添加").font(.title3.bold()).padding(.horizontal, 16)
            ScrollView(.horizontal) {
                LazyHStack(alignment: .top, spacing: 14) {
                    ForEach(recent) { b in
                        Button { tapBook(b, resume: true) } label: {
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
                    Button { tapBook(b, resume: true) } label: {
                        VStack(alignment: .leading, spacing: 6) {
                            ReadingCoverView(book: b)
                                .aspectRatio(0.72, contentMode: .fit)
                                .clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                                .overlay(alignment: .topTrailing) {
                                    Text(b.isSeries ? "\(b.chapters.count)话" : b.format.badge)
                                        .font(.caption2.weight(.semibold))
                                        .padding(.horizontal, 7).frame(height: 20)
                                        .glass(in: Capsule())
                                        .padding(6)
                                }
                            Text(b.title).font(.subheadline).lineLimit(1)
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
            if b.isSeries { Button { series = b } label: { Label("查看全部章节", systemImage: "list.bullet") } }
            Button { store.clearProgress(b.id); open = ReadOpen(book: b, chapter: 0) } label: { Label("从头阅读", systemImage: "arrow.counterclockwise") }
        }
        Section {
            Button { store.markFinished(b) } label: { Label("标为已读完", systemImage: "checkmark.circle") }
            Button { store.clearProgress(b.id) } label: { Label("清除阅读进度", systemImage: "eraser") }
        }
        Section {
            Button(role: .destructive) { store.removeBook(b) } label: { Label("从阅读库移除", systemImage: "trash") }
        }
    }

    private func tapBook(_ b: ReadBook, resume: Bool) {
        if b.kind == .comic, b.isSeries, store.prog(b.id) == nil { series = b; return }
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
        .task(id: book.id) {
            if let c = ReadingCovers.cached(book.id) { img = c; return }
            img = await ReadingCovers.load(book)
        }
    }
}

/// 漫画系列：章节列表
struct ReadingSeriesView: View {
    let bookId: String
    @ObservedObject private var store = ReadingStore.shared
    @State private var open: ReadOpen?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .top) {
            TimeMeshBackground()
            if let b = store.book(bookId) {
                let p = store.prog(b.id)
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        HStack {
                            Button { dismiss() } label: { Image(systemName: "chevron.left").font(.headline).frame(width: 44, height: 44) }
                                .glass(in: Circle(), interactive: true)
                            Spacer()
                        }
                        HStack(alignment: .bottom, spacing: 16) {
                            ReadingCoverView(book: b).frame(width: 110, height: 150).clipShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                            VStack(alignment: .leading, spacing: 8) {
                                Text(b.title).font(.title2.bold()).lineLimit(2)
                                Text("共 \(b.chapters.count) 话 · \(b.format.badge)").font(.subheadline).foregroundStyle(.white.opacity(0.75))
                                Button { open = ReadOpen(book: b, chapter: nil) } label: {
                                    Text(p == nil ? "开始阅读" : "继续 \(b.chapters.indices.contains(p!.chapter) ? b.chapters[p!.chapter].title : "")")
                                        .font(.subheadline.weight(.semibold)).lineLimit(1)
                                        .padding(.horizontal, 16).frame(height: 38)
                                }
                                .buttonStyle(.plain)
                                .glass(in: Capsule(), interactive: true)
                            }
                        }
                        LazyVStack(spacing: 0) {
                            ForEach(Array(b.chapters.enumerated()), id: \.element.id) { i, c in
                                Button { open = ReadOpen(book: b, chapter: i) } label: {
                                    HStack {
                                        Text(c.title).font(.body).lineLimit(1)
                                        Spacer()
                                        if p?.chapter == i { Image(systemName: "bookmark.fill").foregroundStyle(.yellow) }
                                        else if let p, i < p.chapter { Text("已读").font(.caption).foregroundStyle(.white.opacity(0.5)) }
                                    }
                                    .padding(.horizontal, 16).frame(height: 50)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                if i < b.chapters.count - 1 { Divider().overlay(.white.opacity(0.12)).padding(.leading, 16) }
                            }
                        }
                        .glassCard(20)
                    }
                    .padding(.horizontal, 16)
                    .padding(.bottom, 120)
                }
                .scrollIndicators(.hidden)
                .hideTopEdge()
            }
        }
        .foregroundStyle(.white)
        .toolbar(.hidden, for: .navigationBar)
        .fullScreenCover(item: $open) { o in ReadingReaderHost(open: o) }
    }
}

/// 漫画 / 电子书阅读器入口
struct ReadingReaderHost: View {
    let open: ReadOpen
    var body: some View {
        if open.book.kind == .comic {
            ReadingComicReader(book: open.book, chapter: open.chapter)
        } else {
            ReadingEbookReader(book: open.book)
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
    static func match(_ books: [ReadBook], _ q: String) -> [ReadBook] {
        let t = q.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return [] }
        let qq = t.lowercased().filter { $0 != " " }
        let py = !qq.isEmpty && qq.allSatisfy { $0.isASCII && ($0.isLetter) }
        var out: [ReadBook] = []
        for b in books {
            if Task.isCancelled { break }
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
