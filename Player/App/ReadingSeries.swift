import SwiftUI
import UIKit

// MARK: - 1.23.193 漫画系列详情页（大封面 / 卷与章节 / 详细信息 / 手动匹配）
// 背景用 TimeMeshBackground + 玻璃卡片；只观察 ReadingStore / ReadingMeta。

extension ReadingStore {
    /// 没读完的卷 / 话数
    func unread(_ b: ReadBook) -> Int {
        guard let p = prog(b.id) else { return b.chapters.count }
        if p.percent >= 0.999 { return 0 }
        return max(0, b.chapters.count - min(b.chapters.count, p.chapterIndex(in: b)))
    }
}

/// 书架卡片右上角：系列 = 未读数；单本 = 格式
struct ReadShelfBadge: View {
    let book: ReadBook
    let unread: Int
    var body: some View {
        Group {
            if book.isSeries {
                if unread == 0 {
                    Image(systemName: "checkmark").font(.caption2.weight(.bold)).frame(width: 22, height: 22).glass(in: Circle())
                } else {
                    Text("\(unread)").font(.caption.weight(.bold)).monospacedDigit()
                        .padding(.horizontal, 7).frame(minWidth: 22).frame(height: 22)
                        .background(Capsule().fill(ReadingHomeView.gold))
                        .foregroundStyle(Color(white: 0.1))
                }
            } else {
                Text(book.format.badge).font(.caption2.weight(.semibold)).padding(.horizontal, 7).frame(height: 20).glass(in: Capsule())
            }
        }
        .padding(6)
    }
}

/// 某一卷 / 话自己的封面（第一卷就是整部的封面）
enum ReadVolume {
    static func book(_ b: ReadBook, _ i: Int) -> ReadBook {
        guard i > 0, b.chapters.indices.contains(i) else { return b }
        let c = b.chapters[i]
        return ReadBook(id: b.id + "#" + c.file.id, kind: b.kind, title: c.title, sourceId: c.sid ?? b.sourceId, folderId: b.folderId, chapters: [c], added: b.added)
    }
    /// 1.23.203 电子书系列的某一卷：自己的文件、自己的进度（id = 系列 id#文件 id，进度汇总回系列）
    @MainActor static func ebook(_ b: ReadBook, _ chapter: Int?) -> ReadBook {
        guard b.kind == .ebook, b.isSeries else { return b }
        let i = chapter ?? ReadingStore.shared.prog(b.id)?.chapterIndex(in: b) ?? 0
        let c = b.chapters[min(max(0, i), b.chapters.count - 1)]
        var v = ReadBook(id: b.id + "#" + c.file.id, kind: .ebook, title: c.title, sourceId: b.sourceId, folderId: b.folderId, chapters: [c], added: b.added)
        v.author = b.author
        return v
    }
    enum State { case unread, reading(String), read }
    static func state(_ b: ReadBook, _ p: ReadProgress?, _ i: Int) -> State {
        guard let p else { return .unread }
        if p.percent >= 0.999 || i < p.chapterIndex(in: b) { return .read }
        if i == p.chapterIndex(in: b) { return .reading(p.pages > 0 ? "\(p.page + 1)/\(p.pages) 页" : "在读") }
        return .unread
    }
    static func downloaded(_ b: ReadBook, _ c: ReadChapter) -> Bool {
        guard c.format != .images else { return false }
        return FileManager.default.fileExists(atPath: ReadingFiles.localURL(c.sid ?? b.sourceId, c.file).path)
    }
}

struct ReadingSeriesView: View {
    let bookId: String
    @ObservedObject private var store = ReadingStore.shared
    @ObservedObject private var meta = ReadingMeta.shared
    @State private var open: ReadOpen?
    @State private var showList = false
    @State private var showMatch = false
    @State private var expanded = false
    @State private var hero: UIImage?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ZStack(alignment: .top) {
            TimeMeshBackground()
            if let b = store.book(bookId) {
                let m = meta.meta(b.id)
                ScrollView {
                    VStack(alignment: .leading, spacing: 26) {
                        header(b, m)
                        readButton(b)
                        if b.isSeries { volumes(b) }
                        details(b, m)
                    }
                    .padding(.bottom, 120)
                }
                .scrollIndicators(.hidden)
                .ignoresSafeArea(edges: .top)
                topBar(b)
                    .task(id: m?.cover ?? "") { await loadHero(b, m) }
                    .onAppear { if m == nil || m?.state == ReadMeta.State.none { meta.retry(b) } }
            } else {
                topBarBackOnly
            }
        }
        .foregroundStyle(.white)
        .toolbar(.hidden, for: .navigationBar)
        .fullScreenCover(item: $open) { o in ReadingReaderHost(open: o) }
        .navigationDestination(isPresented: $showList) { ReadingChapterListView(bookId: bookId) }
        .sheet(isPresented: $showMatch) {
            if let b = store.book(bookId) { ReadingMatchSheet(book: b).sheetSize623(.fixed) }
        }
    }

    private func loadHero(_ b: ReadBook, _ m: ReadMeta?) async {
        if hero == nil, let c = ReadingCovers.cached(b.id) { hero = c }
        if let u = m?.cover, let i = await BgmImages.load(u) { hero = i; return }
        if hero == nil { hero = await ReadingCovers.load(b) }
    }

    // MARK: 顶部

    private var topBarBackOnly: some View {
        HStack {
            Button { dismiss() } label: { Image(systemName: "chevron.left").font(.headline).frame(width: 44, height: 44) }
                .buttonStyle(.plain).glass(in: Circle(), interactive: true)
                .accessibilityLabel("返回")
            Spacer()
        }
        .padding(.horizontal, 16)
    }

    private func topBar(_ b: ReadBook) -> some View {
        HStack {
            Button { dismiss() } label: { Image(systemName: "chevron.left").font(.headline).frame(width: 44, height: 44) }
                .buttonStyle(.plain).glass(in: Circle(), interactive: true)
                .accessibilityLabel("返回")
            Spacer()
            LockedMenu {
                Section {
                    Button { meta.retry(b) } label: { Label("重试在线补全", systemImage: "arrow.clockwise") }
                    Button { showMatch = true } label: { Label("手动匹配信息", systemImage: "magnifyingglass") }
                }
                Section {
                    Button { store.clearProgress(b.id); open = ReadOpen(book: b, chapter: 0) } label: { Label("从头阅读", systemImage: "arrow.counterclockwise") }
                    Button { store.markFinished(b) } label: { Label("标为已读完", systemImage: "checkmark.circle") }
                    Button { store.clearProgress(b.id) } label: { Label("清除阅读进度", systemImage: "eraser") }
                }
                Section {
                    Button(role: .destructive) { ReadDeleteCenter.shared.request(b) } label: { Label("删除源文件（网盘上也删）…", systemImage: "trash.slash") }
                }
                // 1.23.218 从「文件」导入的：删本机副本
                if b.sourceId == ReadImported.sid || b.chapters.contains(where: { $0.sid == ReadImported.sid }) {
                    Section {
                        Button(role: .destructive) { store.removeBook(b); dismiss() } label: { Label("删除本机副本", systemImage: "trash") }
                    }
                }
            } label: {
                Image(systemName: "ellipsis").font(.headline).frame(width: 44, height: 44).glass(in: Circle(), interactive: true)
            }
            .accessibilityLabel("更多操作")
        }
        .padding(.horizontal, 16)
    }

    // MARK: 大封面

    private func header(_ b: ReadBook, _ m: ReadMeta?) -> some View {
        let w = UIScreen.main.bounds.width
        let h = min(560, w * 1.3)
        return ZStack(alignment: .bottom) {
            Group {
                if let hero {
                    Image(uiImage: hero).resizable().scaledToFill()
                } else {
                    ReadingCoverView(book: b)
                }
            }
            .frame(width: w, height: h)
            .clipped()
            .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.62), .init(color: .clear, location: 1)],
                                 startPoint: .top, endPoint: .bottom))
            .overlay(alignment: .bottom) {
                LinearGradient(colors: [.clear, .black.opacity(0.35)], startPoint: .center, endPoint: .bottom).allowsHitTesting(false)
            }
            VStack(spacing: 6) {
                // 1.23.214 标题用系列名（ComicInfo Series 优先；ComicInfo Title 只是章名）
                Text(ReadingMeta.displayTitle(b)).font(.system(size: 32, weight: .bold)).multilineTextAlignment(.center).lineLimit(3).minimumScaleFactor(0.6)
                    .shadow(color: .black.opacity(0.5), radius: 8, x: 0, y: 2)
                if let n = m?.displayName, ReadName.norm(n) != ReadName.norm(ReadingMeta.displayTitle(b)) {
                    Text(n).font(.subheadline).foregroundStyle(.white.opacity(0.8)).lineLimit(1)
                }
                let sub = [m?.displayAuthors, b.isSeries ? "\(b.chapters.count) \(ReadName.isVolume(b.chapters[0].title) ? "卷" : "话")" : b.format.badge]
                    .compactMap { $0 }.joined(separator: " · ")
                Text(sub).font(.footnote).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 6)
        }
        .frame(width: w, height: h)
    }

    // MARK: 开始 / 继续阅读

    private func readButton(_ b: ReadBook) -> some View {
        let p = store.prog(b.id)
        let done = (p?.percent ?? 0) >= 0.999
        let cur = p.map { b.chapters.indices.contains($0.chapter) ? ReadName.label(b.chapters[$0.chapter].title, series: b.title) : "" } ?? ""
        return VStack(spacing: 8) {
            Button {
                if done { store.clearProgress(b.id); open = ReadOpen(book: b, chapter: 0) } else { open = ReadOpen(book: b, chapter: nil) }
            } label: {
                HStack(spacing: 10) {
                    Image(systemName: "play.fill")
                    Text(p == nil ? "开始阅读" : (done ? "重新阅读" : "继续阅读")).font(.headline)
                }
                .frame(maxWidth: .infinity).frame(height: 52)
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            .glass(in: Capsule(), interactive: true)
            if let p, !done, b.isSeries, !cur.isEmpty {
                Text("读到 \(cur)\(p.pages > 0 ? " · 第\(p.page + 1)/\(p.pages)页" : "")").font(.footnote).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
            }
        }
        .padding(.horizontal, 20)
    }

    // MARK: 卷与章节

    private func volumes(_ b: ReadBook) -> some View {
        let p = store.prog(b.id)
        return VStack(alignment: .leading, spacing: 12) {
            Button { showList = true } label: {
                HStack(spacing: 6) {
                    Text("卷与章节").font(.title3.bold())
                    Image(systemName: "chevron.right").font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.6))
                    Spacer()
                    Text("\(b.chapters.count) 项").font(.subheadline).foregroundStyle(.white.opacity(0.6))
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .padding(.horizontal, 20)
            // 1.23.196 系列文件夹下有子文件夹（单行本 / 连载 / 番外…）→ 按子文件夹分段
            let secs = ReadSections.of(b)
            ForEach(Array(secs.enumerated()), id: \.offset) { _, sec in
                VStack(alignment: .leading, spacing: 8) {
                    if secs.count > 1 {
                        Text(sec.name).font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.75)).padding(.horizontal, 20)
                    }
                    ScrollViewReader { proxy in
                        ScrollView(.horizontal) {
                            LazyHStack(alignment: .top, spacing: 14) {
                                ForEach(sec.idx, id: \.self) { i in
                                    Button { open = ReadOpen(book: b, chapter: i) } label: { volumeCard(b, p, i, b.chapters[i]) }
                                        .buttonStyle(.plain)
                                        .id(i)
                                }
                            }
                            .padding(.horizontal, 20)
                        }
                        .scrollIndicators(.hidden)
                        .onAppear { if let p, let f = sec.idx.first, sec.idx.contains(p.chapterIndex(in: b)), p.chapterIndex(in: b) > f + 1 { proxy.scrollTo(p.chapterIndex(in: b), anchor: .leading) } }
                    }
                }
            }
        }
    }

    private func volumeCard(_ b: ReadBook, _ p: ReadProgress?, _ i: Int, _ c: ReadChapter) -> some View {
        let st = ReadVolume.state(b, p, i)
        return VStack(alignment: .leading, spacing: 6) {
            ReadingCoverView(book: ReadVolume.book(b, i))
                .frame(width: 124, height: 174)
                .clipShape(RoundedRectangle(cornerRadius: 14, style: .continuous))
                .overlay(RoundedRectangle(cornerRadius: 14, style: .continuous).strokeBorder(.white.opacity(0.15), lineWidth: 0.6))
                .overlay(alignment: .topTrailing) {
                    Group {
                        switch st {
                        case .read: Image(systemName: "checkmark.circle.fill").foregroundStyle(.white, .green.opacity(0.85))
                        case .reading: Image(systemName: "bookmark.fill").foregroundStyle(ReadingHomeView.gold)
                        case .unread: EmptyView()
                        }
                    }
                    .font(.body).padding(7)
                }
            Text(ReadName.chapterName(c.title, series: b.title)).font(.subheadline.weight(.semibold)).lineLimit(1)
        }
        .frame(width: 124, alignment: .leading)
        .contentShape(Rectangle())
    }

    // MARK: 详细信息

    private func details(_ b: ReadBook, _ m: ReadMeta?) -> some View {
        let busy = meta.busy.contains(b.id)
        return VStack(alignment: .leading, spacing: 12) {
            Text("详细信息").font(.title3.bold()).padding(.horizontal, 20)
            VStack(alignment: .leading, spacing: 14) {
                if let m, m.state == .matched || m.ci != nil {
                    if m.score != nil || m.date != nil || m.volumes != nil {
                        HStack(spacing: 14) {
                            if let sc = m.score {
                                HStack(spacing: 4) {
                                    Image(systemName: "star.fill").foregroundStyle(ReadingHomeView.gold)
                                    Text(String(format: "%.1f", sc)).font(.headline)
                                    if let v = m.votes, v > 0 { Text("\(v) 人评分").font(.caption).foregroundStyle(.white.opacity(0.6)) }
                                }
                            }
                            if let r = m.rank { Text("排名 #\(r)").font(.caption).foregroundStyle(.white.opacity(0.7)) }
                            Spacer(minLength: 0)
                            if let d = m.date, !d.isEmpty { Text(String(d.prefix(4))).font(.caption).foregroundStyle(.white.opacity(0.7)) }
                        }
                    }
                    if let a = m.displayAuthors { row("作者", a) }
                    if let s = m.displaySummary, !s.isEmpty {
                        Text(s).font(.subheadline).foregroundStyle(.white.opacity(0.88)).lineLimit(expanded ? nil : 6)
                            .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() } }
                    }
                    let tags = m.tags.isEmpty ? ((m.ci?.genre ?? m.ci?.tags).map { $0.components(separatedBy: CharacterSet(charactersIn: ",，、;")) } ?? []) : m.tags
                    if !tags.isEmpty { tagRow(tags.map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }) }
                    if !m.comments.isEmpty { commentsView(m.comments) }
                    if m.subject != nil {
                        Text(m.locked ? "信息来自 Bangumi（已手动匹配）" : "信息来自 Bangumi").font(.caption2).foregroundStyle(.white.opacity(0.5))
                    } else if m.ci != nil {
                        Text("信息来自 ComicInfo.xml").font(.caption2).foregroundStyle(.white.opacity(0.5))
                    }
                } else if busy {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("正在在线补全…").font(.subheadline) }
                } else if m?.state == .failed {
                    Text("在线补全失败（网络或 Bangumi 暂时不可用）").font(.subheadline).foregroundStyle(.white.opacity(0.7))
                } else if m?.state == .notFound {
                    Text("未找到匹配的漫画信息").font(.subheadline).foregroundStyle(.white.opacity(0.7))
                } else {
                    Text("还没有在线信息").font(.subheadline).foregroundStyle(.white.opacity(0.7))
                }
                Divider().overlay(.white.opacity(0.15))
                HStack(spacing: 10) {
                    Button { meta.retry(b) } label: {
                        HStack(spacing: 6) {
                            if busy { ProgressView().controlSize(.mini) } else { Image(systemName: "arrow.clockwise") }
                            Text("重试在线补全")
                        }
                        .font(.subheadline.weight(.semibold)).padding(.horizontal, 14).frame(height: 38)
                        .contentShape(Capsule())
                    }
                    .buttonStyle(.plain).glass(in: Capsule(), interactive: true)
                    .disabled(busy)
                    Button { showMatch = true } label: {
                        HStack(spacing: 6) { Image(systemName: "magnifyingglass"); Text("手动匹配信息") }
                            .font(.subheadline.weight(.semibold)).padding(.horizontal, 14).frame(height: 38)
                            .contentShape(Capsule())
                    }
                    .buttonStyle(.plain).glass(in: Capsule(), interactive: true)
                }
                if m?.locked == true {
                    Button { meta.unlock(b) } label: { Text("取消手动匹配，改回自动").font(.caption).foregroundStyle(.white.opacity(0.65)) }
                        .buttonStyle(.plain)
                }
                row("本数", "\(b.chapters.count)")
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .glassCard(22)
            .padding(.horizontal, 16)
        }
    }

    private func row(_ k: String, _ v: String) -> some View {
        HStack(alignment: .firstTextBaseline, spacing: 12) {
            Text(k).font(.subheadline).foregroundStyle(.white.opacity(0.6)).frame(width: 40, alignment: .leading)
            Text(v).font(.subheadline).lineLimit(3)
            Spacer(minLength: 0)
        }
    }

    private func tagRow(_ tags: [String]) -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(Array(tags.prefix(12).enumerated()), id: \.offset) { _, t in
                    Text(t).font(.caption).padding(.horizontal, 10).frame(height: 26).glass(in: Capsule())
                }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func commentsView(_ cs: [ReadComment]) -> some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 6) { Image(systemName: "text.bubble"); Text("Bangumi 短评").font(.subheadline.weight(.semibold)) }
            ForEach(cs.prefix(6)) { c in
                VStack(alignment: .leading, spacing: 4) {
                    HStack(spacing: 6) {
                        Text(c.user.isEmpty ? "匿名" : c.user).font(.caption.weight(.semibold)).lineLimit(1)
                        if c.rate > 0 {
                            HStack(spacing: 1) {
                                ForEach(0..<5, id: \.self) { k in
                                    Image(systemName: Double(c.rate) / 2 >= Double(k) + 1 ? "star.fill" : (Double(c.rate) / 2 > Double(k) ? "star.leadinghalf.filled" : "star"))
                                }
                            }
                            .font(.system(size: 9)).foregroundStyle(ReadingHomeView.gold)
                        }
                        Spacer(minLength: 0)
                        if let d = c.date { Text(d, format: .dateTime.year().month().day()).font(.caption2).foregroundStyle(.white.opacity(0.5)) }
                    }
                    Text(c.text).font(.footnote).foregroundStyle(.white.opacity(0.85)).lineLimit(4)
                }
                .padding(10)
                .frame(maxWidth: .infinity, alignment: .leading)
                .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(.white.opacity(0.06)))
            }
        }
    }
}

/// 全部卷与章节（列表）
struct ReadingChapterListView: View {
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
                    VStack(alignment: .leading, spacing: 16) {
                        HStack(spacing: 12) {
                            Button { dismiss() } label: { Image(systemName: "chevron.left").font(.headline).frame(width: 44, height: 44) }
                                .buttonStyle(.plain).glass(in: Circle(), interactive: true)
                                .accessibilityLabel("返回")
                            VStack(alignment: .leading, spacing: 2) {
                                Text("卷与章节").font(.title2.bold())
                                Text("\(b.title) · \(b.chapters.count) 项").font(.footnote).foregroundStyle(.white.opacity(0.7)).lineLimit(1)
                            }
                            Spacer()
                        }
                        LazyVStack(spacing: 0) {
                            ForEach(Array(b.chapters.enumerated()), id: \.element.id) { i, c in
                                if let h = ReadSections.header(b, i) {
                                    Text(h).font(.headline).foregroundStyle(.white.opacity(0.8))
                                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, i == 0 ? 0 : 14).padding(.bottom, 6)
                                }
                                Button { open = ReadOpen(book: b, chapter: i) } label: {
                                    HStack(spacing: 12) {
                                        ReadingCoverView(book: ReadVolume.book(b, i)).frame(width: 44, height: 62)
                                            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                        VStack(alignment: .leading, spacing: 3) {
                                            Text(ReadName.chapterName(c.title, series: b.title)).font(.body).lineLimit(1)
                                        }
                                        Spacer()
                                        switch ReadVolume.state(b, p, i) {
                                        case .read: Text("已读").font(.caption).foregroundStyle(.white.opacity(0.5))
                                        case .reading(let t): HStack(spacing: 4) { Image(systemName: "bookmark.fill"); Text(t) }.font(.caption).foregroundStyle(ReadingHomeView.gold)
                                        case .unread: EmptyView()
                                        }
                                    }
                                    .padding(.horizontal, 14).padding(.vertical, 8)
                                    .contentShape(Rectangle())
                                }
                                .buttonStyle(.plain)
                                if i < b.chapters.count - 1 { Divider().overlay(.white.opacity(0.12)).padding(.leading, 70) }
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

/// 手动匹配：搜 Bangumi 书籍条目，选一个锁定
struct ReadingMatchSheet: View {
    let book: ReadBook
    @State private var q = ""
    @State private var results: [BgmCandidate] = []
    @State private var loading = false
    @State private var error: String?
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        NavigationStack {
            List { Group {
                Section {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(.secondary)
                        TextField("书名", text: $q).tint(.textSelection833).submitLabel(.search).onSubmit { Task { await search() } }
                            .autocorrectionDisabled()
                        if loading { ProgressView().controlSize(.small) }
                    }
                }
                if let error { Section { Text(error).font(.footnote).foregroundStyle(.secondary) } }
                Section {
                    ForEach(results) { c in
                        Button {
                            Task { await ReadingMeta.shared.lock(book.id, c) }
                            dismiss()
                        } label: {
                            HStack(spacing: 12) {
                                AsyncImage(url: c.image.flatMap(URL.init(string:))) { ph in
                                    if let i = ph.image { i.resizable().scaledToFill() } else { Color.white.opacity(0.08) }
                                }
                                .frame(width: 48, height: 68)
                                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                                VStack(alignment: .leading, spacing: 3) {
                                    Text(c.title).font(.body).lineLimit(2)
                                    if !c.nameCN.isEmpty, c.nameCN != c.name { Text(c.name).font(.caption).foregroundStyle(.secondary).lineLimit(1) }
                                    Text([c.year, c.volumes.map { "\($0) 卷" }, c.series ? "系列" : "单行本", c.score.map { "匹配度 \(String(format: "%.2f", $0))" + (c.why.map { "（\($0)）" } ?? "") }].compactMap { $0 }.joined(separator: " · "))
                                        .font(.caption).foregroundStyle(.secondary)
                                }
                                Spacer(minLength: 0)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                    }
                } footer: { Text("选中后锁定这个条目，自动补全不会再改它。").font(.caption) }
            }.glassRows() }
            .scrollContentBackground(.hidden)
            .background { TimeMeshBackground() }
            .environment(\.colorScheme, .dark)   // 849 深底钉深色字
            .navigationTitle("手动匹配信息")
            .scrollDismissesKeyboard(.interactively)   // 801 滚动收键盘
            .tapBlankDismissKeyboard801()   // 801 点空白收键盘
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
        .task {
            if q.isEmpty {
                let c = ReadName.clean(book.title)
                q = c.isEmpty ? book.title : c
                // 1.23.220 自动匹配时留下的候选：直接列出，不重新搜索
                if let sg = ReadingMeta.shared.meta(book.id)?.suggest, !sg.isEmpty { results = sg; return }
                await search()
            }
        }
    }

    private func search() async {
        let t = q.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        loading = true; error = nil
        defer { loading = false }
        do {
            var all = try await BgmAPI.search(t, limit: 20)
            if all.isEmpty {
                for v in [ReadName.toHans(t), ReadName.toHant(t)] where v != t {
                    all = try await BgmAPI.search(v, limit: 20)
                    if !all.isEmpty { break }
                }
            }
            results = all
            if all.isEmpty { error = "没有搜到。可以换个译名、原名或去掉副标题再试。" }
        } catch {
            self.error = "搜索失败：\(error.localizedDescription)"
        }
    }
}

/// 1.23.196 系列里的子文件夹分段（单行本 / 连载 / 番外…），没有子文件夹 = 一段
enum ReadSections {
    struct Sec { var name: String; var idx: [Int] }
    static func of(_ b: ReadBook) -> [Sec] {
        var out: [Sec] = []
        for (i, c) in b.chapters.enumerated() {
            let n = c.section ?? "正篇"
            if let l = out.last, l.name == n { out[out.count - 1].idx.append(i) } else { out.append(Sec(name: n, idx: [i])) }
        }
        return out
    }
    /// 列表页：这一项是一段的开头就返回段名（只有一段时不显示）
    static func header(_ b: ReadBook, _ i: Int) -> String? {
        guard b.chapters.contains(where: { $0.section != nil }) else { return nil }
        let n = b.chapters[i].section ?? "正篇"
        if i > 0, (b.chapters[i - 1].section ?? "正篇") == n { return nil }
        return n
    }
}
