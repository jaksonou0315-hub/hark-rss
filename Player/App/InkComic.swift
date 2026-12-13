import SwiftUI
import UIKit

// MARK: - 漫画（墨与纸样式）1.23.248
// 漫画从「阅读」拆出来，单独一个分类：媒体库右上角 漫画 → 书架 → 详情 → 阅读器。
// 数据仍是阅读频道自己的 ReadingStore（网盘直读、进度、封面都保留），这里只换界面。
// 米白纸感 + 墨黑 + 一抹朱红；玻璃全用无色透明玻璃，颜色只来自底下的封面晕染。

enum InkC {
    static let paper   = Color(red: 0.961, green: 0.941, blue: 0.910)   // #F5F0E8
    static let surface = Color(red: 1.000, green: 0.992, blue: 0.976)   // #FFFDF9
    static let ink     = Color(red: 0.106, green: 0.102, blue: 0.090)   // #1B1A17
    static let muted   = Color(red: 0.420, green: 0.392, blue: 0.357)   // #6B645B
    static let line    = Color(red: 0.894, green: 0.863, blue: 0.812)   // #E4DCCF
    static let seal    = Color(red: 0.761, green: 0.212, blue: 0.122)   // #C2361F 朱红
    static let large    = Font.system(size: 28, weight: .bold)
    static let title    = Font.system(size: 20, weight: .semibold)
    static let headline = Font.system(size: 15, weight: .semibold)
    static let body     = Font.system(size: 15)
    static let sub      = Font.system(size: 13)
    static let caption  = Font.system(size: 12)
    static let tiny     = Font.system(size: 12, weight: .medium)
}

/// 漫画收藏（只存 id）
enum InkFav {
    private static let key = "comic.favorites"
    static var ids: Set<String> { Set(UserDefaults.standard.stringArray(forKey: key) ?? []) }
    static func has(_ id: String) -> Bool { ids.contains(id) }
    static func toggle(_ id: String) {
        var s = ids
        if s.contains(id) { s.remove(id) } else { s.insert(id) }
        UserDefaults.standard.set(Array(s), forKey: key)
    }
}

/// 背景晕染：一本书的封面放大重度模糊，再盖一层纸色；没有封面时用朱红 / 墨色 / 赭石三团
struct InkAmbient: View {
    var bookId: String?
    var strength: Double = 0.5
    @State private var img: UIImage?
    var body: some View {
        ZStack {
            InkC.paper
            if let img {
                Image(uiImage: img).resizable().scaledToFill()
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .scaleEffect(1.4).blur(radius: 60).opacity(strength).clipped()
            } else {
                Circle().fill(InkC.seal.opacity(0.22)).frame(width: 340).blur(radius: 90).offset(x: 120, y: -260)
                Circle().fill(InkC.ink.opacity(0.10)).frame(width: 380).blur(radius: 100).offset(x: -140, y: 220)
                Circle().fill(Color(red: 0.85, green: 0.66, blue: 0.40).opacity(0.25)).frame(width: 300).blur(radius: 90).offset(x: -60, y: -40)
            }
            LinearGradient(colors: [InkC.paper.opacity(0.35), InkC.paper.opacity(0.65)], startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .task(id: bookId) { img = bookId.flatMap { ReadingCovers.cached($0) } }
    }
}

private struct InkCircle: ViewModifier {
    var size: CGFloat = 40
    func body(content: Content) -> some View {
        content.frame(width: size, height: size).contentShape(Circle()).glass(in: Circle(), interactive: true)
    }
}

enum InkSort: String, CaseIterable, Identifiable {
    case recent = "最近阅读", added = "最近添加", title = "书名"
    var id: String { rawValue }
}

// MARK: - 书架

struct InkComicHome: View {
    @ObservedObject private var store = ReadingStore.shared
    @ObservedObject private var imp = ReadImport.shared
    @Environment(\.dismiss) private var dismiss
    @AppStorage("comic.tab") private var tab = 0
    @AppStorage("comic.sort") private var sortRaw = InkSort.recent.rawValue
    @AppStorage("comic.list") private var listLayout = false
    @State private var query = ""
    @State private var detail: ReadBook?
    @State private var showAdd = false
    @State private var showImport = false
    @State private var favTick = 0
    private let tabs = ["全部", "在读", "收藏", "我的"]     // 1.23.248 原墨与纸「我的」放在收藏后面

    private var sort: InkSort { InkSort(rawValue: sortRaw) ?? .recent }
    private var all: [ReadBook] { store.list(.comic) }
    private var items: [ReadBook] {
        _ = favTick
        var base = all
        if tab == 1 { let ids = Set(store.continueList(.comic).map(\.0.id)); base = base.filter { ids.contains($0.id) } }
        if tab == 2 { let f = InkFav.ids; base = base.filter { f.contains($0.id) } }
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty { base = base.filter { ReadingMeta.displayTitle($0).localizedCaseInsensitiveContains(q) } }
        switch sort {
        case .recent:
            let t = Dictionary(store.continueList(.comic).map { ($0.0.id, $0.1.updated) }, uniquingKeysWith: { a, _ in a })
            return base.sorted { (t[$0.id] ?? $0.added) > (t[$1.id] ?? $1.added) }
        case .added: return base.sorted { $0.added > $1.added }
        case .title: return base.sorted { ReadExt.natural(ReadingMeta.displayTitle($0), ReadingMeta.displayTitle($1)) }
        }
    }
    private var statusLine: String? {
        if let s = store.status, store.statusKind == nil || store.statusKind == .comic { return s }
        let a = imp.items.filter { $0.kind == .comic && $0.stage.active }.count
        if a > 0 { return "正在补全资料 \(a) 本" }
        let f = imp.items.filter { $0.kind == .comic && $0.stage == .failed }.count
        return f > 0 ? "\(f) 项扫描失败" : nil
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                header
                if let s = statusLine {
                    Button { showImport = true } label: {
                        HStack(spacing: 8) {
                            if store.status != nil || imp.activeCount > 0 { ProgressView().controlSize(.small) }
                            else { Image(systemName: "exclamationmark.circle.fill").foregroundStyle(InkC.seal) }
                            Text(s).font(InkC.sub).lineLimit(1)
                            Image(systemName: "chevron.right").font(.caption2).opacity(0.6)
                        }
                        .foregroundStyle(InkC.ink)
                        .padding(.horizontal, 14).frame(height: 34).glass(in: Capsule(), interactive: true)
                    }
                    .buttonStyle(.plain)
                }
                tabBar      // 书库为空时也显示，好进「我的」
                if tab == 3 {
                    InkComicMine()
                } else if !all.isEmpty {
                    HStack {
                        Image(systemName: "magnifyingglass").foregroundStyle(InkC.muted)
                        TextField("搜索书名", text: $query).foregroundStyle(InkC.ink)
                    }
                    .padding(.horizontal, 14).frame(height: 42)
                    .glass(in: Capsule())
                }
                if tab == 0, query.isEmpty, let c = store.continueList(.comic).first { continueCard(c.0, c.1) }
                if tab == 3 {
                    EmptyView()
                } else if all.isEmpty {
                    emptyState
                } else if items.isEmpty {
                    Text(query.isEmpty ? "这里还没有书" : "没有找到「\(query)」").foregroundStyle(InkC.muted)
                        .frame(maxWidth: .infinity).padding(.top, 60)
                } else if listLayout {
                    list
                } else {
                    shelf
                }
            }
            .padding(20)
            .padding(.bottom, 100)
        }
        .scrollIndicators(.hidden)
        .refreshable { store.rescanAll(.comic) }      // 下拉 = 只重扫漫画文件夹
        .background(InkAmbient(bookId: store.continueList(.comic).first?.0.id ?? all.first?.id))
        .foregroundStyle(InkC.ink)
        .environment(\.colorScheme, .light)
        .toolbar(.hidden, for: .navigationBar)
        .readDeleteDialogs()
        .navigationDestination(item: $detail) { b in InkComicDetail(bookId: b.id) }
        .sheet(isPresented: $showAdd) { ReadingAddSheet(kind: .comic) }
        .sheet(isPresented: $showImport) { ReadingImportSheet().presentationDetents([.medium, .large]) }
        .onAppear { ReadingNav.fromReading = true }
        .task(id: store.books.count) {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            ReadingMeta.shared.autoFill(store.list(.comic))
        }
    }

    private var header: some View {
        HStack(alignment: .center, spacing: 12) {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left").font(InkC.headline).foregroundStyle(InkC.ink).modifier(InkCircle())
            }
            .buttonStyle(.plain)
            HStack(alignment: .firstTextBaseline, spacing: 8) {
                Text("漫画").font(InkC.large)
                Text("\(all.count) 本").font(InkC.body).foregroundStyle(InkC.muted)
            }
            Spacer()
            LockedMenu {
                Section("排序") {
                    ForEach(InkSort.allCases) { s in
                        Button { sortRaw = s.rawValue } label: { if sort == s { Label(s.rawValue, systemImage: "checkmark") } else { Text(s.rawValue) } }
                    }
                }
                Section("显示") {
                    Button { listLayout = false } label: { Label("书架", systemImage: listLayout ? "square.grid.3x2" : "checkmark") }
                    Button { listLayout = true } label: { Label("列表", systemImage: listLayout ? "checkmark" : "list.bullet") }
                }
            } label: {
                Image(systemName: listLayout ? "list.bullet" : "square.grid.3x2").font(InkC.body).foregroundStyle(InkC.ink).modifier(InkCircle())
            }
            .opacity(all.isEmpty ? 0 : 1)
            Button { showAdd = true } label: {
                Image(systemName: "plus").font(InkC.headline).foregroundStyle(.white)
                    .frame(width: 40, height: 40).background(InkC.seal, in: Circle()).contentShape(Circle())
            }
            .buttonStyle(.plain)
        }
    }

    private var tabBar: some View {
        HStack(spacing: 24) {
            ForEach(tabs.indices, id: \.self) { i in
                Button { withAnimation(.snappy) { tab = i } } label: {
                    VStack(spacing: 6) {
                        Text(tabs[i]).font(InkC.headline.weight(tab == i ? .bold : .regular))
                            .foregroundStyle(tab == i ? InkC.ink : InkC.muted)
                        Rectangle().fill(tab == i ? InkC.seal : .clear).frame(width: 20, height: 3)
                    }
                }
                .buttonStyle(.plain)
            }
        }
    }

    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "books.vertical").font(.system(size: 44)).foregroundStyle(InkC.line)
            Text("书架空空的").font(InkC.title)
            Text("CBZ / ZIP · CBR / RAR · PDF · 图片文件夹").font(InkC.caption).foregroundStyle(InkC.muted)
            Button { showAdd = true } label: {
                Label("添加漫画文件夹 / 导入", systemImage: "plus").font(InkC.headline).foregroundStyle(.white)
                    .frame(maxWidth: 280, minHeight: 48)
                    .background(InkC.seal, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
            }
            .buttonStyle(.plain)
            Text("也可以到「文件源」里长按放漫画的文件夹，选「添加到阅读库」→「漫画」。漫画文件夹在漫画主页「我的」里统一管理。")
                .font(InkC.caption).foregroundStyle(InkC.muted).multilineTextAlignment(.center)
        }
        .frame(maxWidth: .infinity).padding(.top, 50).padding(.horizontal, 12)
    }

    private func fraction(_ b: ReadBook) -> Double { store.prog(b.id)?.percent ?? 0 }

    private func continueCard(_ b: ReadBook, _ p: ReadProgress) -> some View {
        Button { detail = b } label: {
            HStack(spacing: 16) {
                ReadingCoverView(book: b).frame(width: 78, height: 117)
                    .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                VStack(alignment: .leading, spacing: 8) {
                    Text("继续阅读").font(InkC.caption.bold()).foregroundStyle(InkC.seal)
                    Text(ReadingMeta.displayTitle(b)).font(InkC.title).lineLimit(2)
                    Text(ReadingHomeView.progressText(b, p)).font(InkC.caption).foregroundStyle(InkC.muted).lineLimit(1)
                    ProgressView(value: min(1, max(0, p.percent))).tint(InkC.seal)
                    Text("已读 \(Int((p.percent * 100).rounded()))%").font(InkC.tiny.monospacedDigit()).foregroundStyle(InkC.muted)
                }
                Image(systemName: "chevron.right").font(InkC.sub.bold()).foregroundStyle(InkC.muted)
            }
            .padding(14)
            .glass(in: RoundedRectangle(cornerRadius: 20, style: .continuous))
        }
        .buttonStyle(.plain)
        .contextMenu { bookMenu(b) }
    }

    @ViewBuilder private func bookMenu(_ b: ReadBook) -> some View {
        Button { InkFav.toggle(b.id); favTick += 1 } label: {
            Label(InkFav.has(b.id) ? "取消收藏" : "收藏", systemImage: InkFav.has(b.id) ? "heart.slash" : "heart")
        }
        Button { store.clearProgress(b.id) } label: { Label("清除阅读进度", systemImage: "eraser") }
        Button(role: .destructive) { ReadDeleteCenter.shared.request(b) } label: { Label("删除源文件（网盘上也删）…", systemImage: "trash.slash") }
    }

    private func subline(_ b: ReadBook) -> (String, Bool) {
        if let p = store.prog(b.id), p.percent > 0, p.percent < 0.999 { return (ReadingHomeView.progressText(b, p), true) }
        if b.isSeries { return ("\(b.format.badge) · \(b.chapters.count) \(ReadName.isVolume(b.chapters[0].title) ? "卷" : "话")", false) }
        return (b.format.badge, false)
    }

    private var list: some View {
        VStack(spacing: 0) {
            ForEach(items) { b in
                Button { detail = b } label: {
                    HStack(spacing: 14) {
                        ReadingCoverView(book: b).frame(width: 48, height: 72)
                            .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                        VStack(alignment: .leading, spacing: 5) {
                            HStack(spacing: 6) {
                                Text(ReadingMeta.displayTitle(b)).font(InkC.body.bold()).lineLimit(1)
                                if InkFav.has(b.id) { Image(systemName: "heart.fill").font(InkC.tiny).foregroundStyle(InkC.seal) }
                            }
                            let s = subline(b)
                            Text(s.0).font(InkC.caption).foregroundStyle(s.1 ? InkC.seal : InkC.muted).lineLimit(1)
                            if store.prog(b.id) != nil {
                                HStack(spacing: 8) {
                                    ProgressView(value: min(1, fraction(b))).tint(InkC.seal)
                                    Text("\(Int(fraction(b) * 100))%").font(InkC.tiny.monospacedDigit()).foregroundStyle(InkC.seal)
                                }
                            }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.vertical, 10).contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                .contextMenu { bookMenu(b) }
                if b.id != items.last?.id { Divider().overlay(InkC.line).padding(.leading, 62) }
            }
        }
    }

    private var shelf: some View {
        let arr = items
        let rows = stride(from: 0, to: arr.count, by: 3).map { Array(arr[$0..<min($0 + 3, arr.count)]) }
        return LazyVStack(spacing: 22) {
            ForEach(rows.indices, id: \.self) { r in
                VStack(spacing: 0) {
                    HStack(alignment: .bottom, spacing: 16) {
                        ForEach(rows[r]) { b in
                            Button { detail = b } label: {
                                ReadingCoverView(book: b)
                                    .aspectRatio(2/3, contentMode: .fit)
                                    .clipShape(RoundedRectangle(cornerRadius: 4, style: .continuous))
                                    .overlay(alignment: .bottom) {
                                        let f = fraction(b)
                                        if f > 0, f < 0.999 {
                                            ProgressView(value: f).tint(InkC.seal).padding(.horizontal, 6).padding(.bottom, 6)
                                        }
                                    }
                                    .overlay(alignment: .topTrailing) { ReadShelfBadge(book: b, unread: store.unread(b)) }
                                    .shadow(color: Color(red: 0.24, green: 0.16, blue: 0.08).opacity(0.18), radius: 6, y: 4)
                            }
                            .buttonStyle(.plain)
                            .contextMenu { bookMenu(b) }
                        }
                        ForEach(0..<(3 - rows[r].count), id: \.self) { _ in Color.clear.aspectRatio(2/3, contentMode: .fit) }
                    }
                    .padding(.horizontal, 6)
                    // 玻璃搁板
                    RoundedRectangle(cornerRadius: 5, style: .continuous).fill(.clear)
                        .frame(height: 10)
                        .glass(in: RoundedRectangle(cornerRadius: 5, style: .continuous))
                        .padding(.horizontal, -6)
                    HStack(alignment: .top, spacing: 16) {
                        ForEach(rows[r]) { b in
                            let s = subline(b)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(ReadingMeta.displayTitle(b)).font(InkC.caption.bold()).lineLimit(1)
                                Text(s.0).font(InkC.tiny).foregroundStyle(s.1 ? InkC.seal : InkC.muted).lineLimit(1)
                            }
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        ForEach(0..<(3 - rows[r].count), id: \.self) { _ in Color.clear.frame(maxWidth: .infinity) }
                    }
                    .padding(.horizontal, 6).padding(.top, 8)
                }
            }
        }
    }
}

// MARK: - 详情

struct InkComicDetail: View {
    let bookId: String
    @ObservedObject private var store = ReadingStore.shared
    @ObservedObject private var meta = ReadingMeta.shared
    @Environment(\.dismiss) private var dismiss
    @State private var open: ReadOpen?
    @State private var showMatch = false
    @State private var expanded = false
    @State private var ascending = true
    @State private var hero: UIImage?
    @State private var favTick = 0

    var body: some View {
        ZStack(alignment: .top) {
            InkAmbient(bookId: bookId, strength: 0.4)
            if let b = store.book(bookId) {
                let m = meta.meta(b.id)
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        headerBlur
                        info(b, m)
                        actions(b)
                        if let s = m?.displaySummary, !s.isEmpty {
                            Text(s).font(InkC.sub).foregroundStyle(InkC.muted).lineLimit(expanded ? nil : 3)
                                .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { expanded.toggle() } }
                                .padding(.horizontal, 20)
                        }
                        if b.isSeries { chapters(b) }
                    }
                    .padding(.bottom, 100)
                }
                .scrollIndicators(.hidden)
                .ignoresSafeArea(edges: .top)
                .task(id: m?.cover ?? "") {
                    if hero == nil, let c = ReadingCovers.cached(b.id) { hero = c }
                    if let u = m?.cover, let i = await BgmImages.load(u) { hero = i; return }
                    if hero == nil { hero = await ReadingCovers.load(b) }
                }
                .onAppear { if m == nil || m?.state == ReadMeta.State.none { meta.retry(b) } }
                topBar(b)
            } else {
                HStack {
                    Button { dismiss() } label: { Image(systemName: "chevron.left").font(InkC.headline).modifier(InkCircle(size: 44)) }
                        .buttonStyle(.plain)
                    Spacer()
                }
                .padding(.horizontal, 16)
            }
        }
        .foregroundStyle(InkC.ink)
        .environment(\.colorScheme, .light)
        .toolbar(.hidden, for: .navigationBar)
        .readDeleteDialogs()
        .fullScreenCover(item: $open) { o in ReadingReaderHost(open: o) }
        .sheet(isPresented: $showMatch) { if let b = store.book(bookId) { ReadingMatchSheet(book: b) } }
    }

    private func topBar(_ b: ReadBook) -> some View {
        HStack {
            Button { dismiss() } label: { Image(systemName: "chevron.left").font(InkC.headline).modifier(InkCircle(size: 44)) }
                .buttonStyle(.plain)
            Spacer()
            LockedMenu {
                Section {
                    Button { meta.retry(b) } label: { Label("重试在线补全", systemImage: "arrow.clockwise") }
                    Button { showMatch = true } label: { Label("手动匹配信息", systemImage: "sparkle.magnifyingglass") }
                }
                Section {
                    Button { store.clearProgress(b.id); open = ReadOpen(book: b, chapter: 0) } label: { Label("从头阅读", systemImage: "arrow.counterclockwise") }
                    Button { store.markFinished(b) } label: { Label("标为已读完", systemImage: "checkmark.circle") }
                    Button { store.clearProgress(b.id) } label: { Label("清除阅读进度", systemImage: "eraser") }
                }
                Section {
                    Button(role: .destructive) { ReadDeleteCenter.shared.request(b) } label: { Label("删除源文件（网盘上也删）…", systemImage: "trash.slash") }
                }
                if b.sourceId == ReadImported.sid || b.chapters.contains(where: { $0.sid == ReadImported.sid }) {
                    Section {
                        Button(role: .destructive) { store.removeBook(b); dismiss() } label: { Label("删除本机副本", systemImage: "trash") }
                    }
                }
            } label: {
                Image(systemName: "ellipsis").font(InkC.headline).modifier(InkCircle(size: 44))
            }
        }
        .padding(.horizontal, 16)
    }

    private var headerBlur: some View {
        let w = UIScreen.main.bounds.width
        return ZStack {
            if let hero {
                Image(uiImage: hero).resizable().scaledToFill().frame(width: w, height: 300).clipped().blur(radius: 24)
            } else {
                Color.clear
            }
        }
        .frame(width: w, height: 300)
        .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.35), .init(color: .clear, location: 1)],
                             startPoint: .top, endPoint: .bottom))
        .padding(.bottom, -170)
    }

    private func info(_ b: ReadBook, _ m: ReadMeta?) -> some View {
        HStack(alignment: .bottom, spacing: 16) {
            Group {
                if let hero { Image(uiImage: hero).resizable().scaledToFill() } else { ReadingCoverView(book: b) }
            }
            .frame(width: 120, height: 180)
            .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
            .shadow(color: .black.opacity(0.25), radius: 12, y: 8)
            VStack(alignment: .leading, spacing: 6) {
                Text(ReadingMeta.displayTitle(b)).font(InkC.title).lineLimit(3)
                if let a = m?.displayAuthors { Text(a).font(InkC.sub).foregroundStyle(InkC.muted).lineLimit(1) }
                Text(b.isSeries ? "\(b.chapters.count) \(ReadName.isVolume(b.chapters[0].title) ? "卷" : "话") · \(b.format.badge)" : b.format.badge)
                    .font(InkC.caption.monospacedDigit()).foregroundStyle(InkC.muted)
                HStack(spacing: 6) {
                    if let sc = m?.score {
                        Label(String(format: "%.1f", sc), systemImage: "star.fill").font(InkC.caption.weight(.semibold).monospacedDigit()).foregroundStyle(InkC.seal)
                    }
                    ForEach(Array((m?.tags ?? []).prefix(2)), id: \.self) { t in
                        Text(t).font(.system(size: 11)).foregroundStyle(InkC.muted).lineLimit(1)
                            .padding(.horizontal, 8).frame(height: 20).glass(in: Capsule())
                    }
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(.horizontal, 20)
    }

    private func actions(_ b: ReadBook) -> some View {
        let p = store.prog(b.id)
        let done = (p?.percent ?? 0) >= 0.999
        _ = favTick
        return VStack(alignment: .leading, spacing: 10) {
            HStack(spacing: 12) {
                Button {
                    if done { store.clearProgress(b.id); open = ReadOpen(book: b, chapter: 0) } else { open = ReadOpen(book: b, chapter: nil) }
                } label: {
                    HStack(spacing: 8) {
                        Image(systemName: "play.fill")
                        Text(p == nil ? "开始阅读" : (done ? "重新阅读" : "继续阅读 \(ReadingHomeView.progressText(b, p!))")).lineLimit(1)
                    }
                    .font(InkC.headline).foregroundStyle(.white)
                    .frame(maxWidth: .infinity).frame(height: 48)
                    .background(InkC.seal, in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
                Button { withAnimation(.bouncy) { InkFav.toggle(b.id); favTick += 1 } } label: {
                    Image(systemName: InkFav.has(b.id) ? "heart.fill" : "heart").font(InkC.headline)
                        .foregroundStyle(InkFav.has(b.id) ? InkC.seal : InkC.ink)
                        .frame(width: 48, height: 48).contentShape(Rectangle())
                        .glass(in: RoundedRectangle(cornerRadius: 14, style: .continuous), interactive: true)
                }
                .buttonStyle(.plain)
            }
            if let p {
                HStack(spacing: 12) {
                    ProgressView(value: min(1, max(0, p.percent))).tint(InkC.seal)
                    Text("已读 \(Int((p.percent * 100).rounded()))%").font(InkC.caption.monospacedDigit()).foregroundStyle(InkC.muted).fixedSize()
                }
            }
        }
        .padding(.horizontal, 20)
    }

    private func chapters(_ b: ReadBook) -> some View {
        let p = store.prog(b.id)
        let cur = p?.chapterIndex(in: b)
        let secs = ReadSections.of(b)
        return VStack(alignment: .leading, spacing: 12) {
            HStack(spacing: 8) {
                Rectangle().fill(InkC.seal).frame(width: 8, height: 8)
                Text("目录").font(InkC.title)
                Text("\(b.chapters.count)").font(InkC.sub).foregroundStyle(InkC.muted)
                Spacer()
                Button(ascending ? "正序" : "倒序") { withAnimation(.snappy) { ascending.toggle() } }
                    .font(InkC.sub).foregroundStyle(InkC.muted)
            }
            ForEach(Array((ascending ? secs : secs.reversed()).enumerated()), id: \.offset) { _, sec in
                VStack(alignment: .leading, spacing: 6) {
                    if secs.count > 1 { Text(sec.name).font(InkC.caption.weight(.semibold)).foregroundStyle(InkC.muted).padding(.leading, 4) }
                    let idx = ascending ? sec.idx : sec.idx.reversed()
                    LazyVStack(spacing: 0) {
                        ForEach(idx, id: \.self) { i in
                            let read: Bool = { if case .read = ReadVolume.state(b, p, i) { return true }; return false }()
                            let isCur = i == cur && !read
                            Button { open = ReadOpen(book: b, chapter: i) } label: {
                                HStack(spacing: 10) {
                                    Text(String(format: "%02d", i + 1)).font(InkC.caption.monospacedDigit())
                                        .foregroundStyle(isCur ? InkC.seal : InkC.muted).frame(width: 30, alignment: .leading)
                                    Text(ReadName.chapterName(b.chapters[i].title, series: b.title))
                                        .font(InkC.body.weight(isCur ? .bold : .regular)).lineLimit(1)
                                        .foregroundStyle(read ? InkC.muted : InkC.ink)
                                    Spacer(minLength: 6)
                                    if isCur { Text("上次读到").font(InkC.tiny.bold()).foregroundStyle(InkC.seal) }
                                    if read { Image(systemName: "checkmark").font(InkC.tiny.bold()).foregroundStyle(InkC.muted) }
                                }
                                .padding(.horizontal, 14).frame(minHeight: 48)
                                .contentShape(Rectangle())
                            }
                            .buttonStyle(.plain)
                            if i != idx.last { Divider().overlay(InkC.line).padding(.leading, 54) }
                        }
                    }
                    .glass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
                }
            }
        }
        .padding(.horizontal, 20)
    }
}

// MARK: - 漫画主页「我的」（原墨与纸「我的」）

struct InkComicMine: View {
    @ObservedObject private var store = ReadingStore.shared
    @AppStorage("reading.comicDir") private var defDir = "rtl"
    @State private var confirmClear = false
    @State private var showAdd = false

    private var comicFolders: [ReadFolder] { store.folders.filter { $0.kind == .comic } }
    private let dirs: [(String, String)] = [("rtl", "日漫"), ("ltr", "美漫"), ("vertical", "条漫")]

    private func row(_ icon: String, _ title: String, value: String? = nil, chevron: Bool = true, tint: Color = InkC.ink) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).font(InkC.body).foregroundStyle(tint).frame(width: 24)
            Text(title).font(InkC.body).foregroundStyle(tint)
            Spacer(minLength: 6)
            if let value { Text(value).font(InkC.sub).foregroundStyle(InkC.muted).lineLimit(1) }
            if chevron { Image(systemName: "chevron.right").font(InkC.caption.bold()).foregroundStyle(InkC.muted) }
        }
        .padding(.horizontal, 16).frame(minHeight: 50).contentShape(Rectangle())
    }

    private func card<C: View>(_ title: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(title).font(InkC.caption.weight(.semibold)).foregroundStyle(InkC.muted).padding(.leading, 6)
            VStack(spacing: 0) { c() }
                .glass(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
        }
    }

    private var divider: some View { Divider().overlay(InkC.line).padding(.leading, 52) }

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            card("阅读") {
                LockedMenu {
                    ForEach(dirs, id: \.0) { d in
                        Button { defDir = d.0 } label: { if defDir == d.0 { Label(d.1, systemImage: "checkmark") } else { Text(d.1) } }
                    }
                } label: {
                    row("book.pages", "默认阅读模式", value: dirs.first { $0.0 == defDir }?.1 ?? "日漫")
                }
                divider
                NavigationLink { InkComicTranslateSettings() } label: {
                    row("character.bubble", "AI 翻译", value: ReadComicFXStore.global().translate ? "开" : "关")
                }
                .buttonStyle(.plain)
                divider
                row("paintpalette", "AI 上色", value: ReadColorize.available ? "本机模型" : "未安装", chevron: false)
            }
            card("来源") {
                NavigationLink { InkComicFolders() } label: { row("folder", "漫画文件夹", value: "\(comicFolders.count) 个") }
                    .buttonStyle(.plain)
                divider
                Button { showAdd = true } label: { row("plus", "添加文件夹 / 从「文件」导入", chevron: false) }
                    .buttonStyle(.plain)
                divider
                Button { store.rescanAll(.comic) } label: { row("arrow.clockwise", "重新扫描漫画", chevron: false) }
                    .buttonStyle(.plain)
            }
            card("书库") {
                row("books.vertical", "漫画", value: "\(store.list(.comic).count) 部", chevron: false)
                divider
                Button { confirmClear = true } label: { row("trash", "清除漫画阅读记录", chevron: false, tint: InkC.seal) }
                    .buttonStyle(.plain)
            }
            Text("漫画扫描只扫这里的漫画文件夹，影视、音乐、电子书扫描都会跳过它们。画质增强、裁边、上色、滤镜、翻译在阅读器里按书记住。")
                .font(InkC.caption).foregroundStyle(InkC.muted).padding(.horizontal, 6)
        }
        .sheet(isPresented: $showAdd) { ReadingAddSheet(kind: .comic) }
        .confirmationDialog("确定清除所有漫画阅读记录？", isPresented: $confirmClear, titleVisibility: .visible) {
            Button("清除", role: .destructive) { for b in store.books where b.kind == .comic { store.clearProgress(b.id) } }
        } message: { Text("漫画本身会保留。") }
    }
}

/// 漫画默认翻译设置（写入默认阅读设置，阅读器里还能按书改）
struct InkComicTranslateSettings: View {
    @State private var fx = ReadComicFXStore.global()
    private let langs: [(String, String)] = [("auto", "自动"), ("ja", "日语"), ("ko", "韩语"), ("en", "英语")]
    private let targets: [(String, String)] = [("zh-Hans", "简体中文"), ("zh-Hant", "繁体中文"), ("en", "英语"), ("ja", "日语"), ("ko", "韩语")]
    var body: some View {
        Form {
            Group {
                Section { Toggle("默认开启漫画自动翻译", isOn: $fx.translate) } footer: { Text("识别画面文字，把译文贴回气泡。") }
                Section("翻译方式") {
                    Picker("方式", selection: $fx.trEngine) { Text("本地离线").tag("local"); Text("AI 翻译").tag("ai") }.pickerStyle(.segmented)
                    if fx.trEngine == "ai" { NavigationLink("AI 服务设置") { AISettingsPage().navigationTitle("AI 服务") } }
                }
                Section("原文语言") { Picker("原文", selection: $fx.trSource) { ForEach(langs, id: \.0) { Text($0.1).tag($0.0) } } }
                Section("译成") { Picker("译文", selection: $fx.trTarget) { ForEach(targets, id: \.0) { Text($0.1).tag($0.0) } } }
            }
            .glassRows()
        }
        .glassPage()
        .navigationTitle("AI 翻译")
        .navigationBarTitleDisplayMode(.inline)
        .onChange(of: fx) { _, f in ReadComicFXStore.setDefault(f) }
    }
}

/// 漫画文件夹（从「文件源 › 阅读」搬过来）
struct InkComicFolders: View {
    var body: some View {
        ZStack {
            AuroraBackground()
            ReadingSourcesList(kind: .comic) { _ in }
        }
        .navigationTitle("漫画文件夹")
        .navigationBarTitleDisplayMode(.inline)
    }
}
