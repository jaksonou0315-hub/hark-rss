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
    @State private var showShelfManage = false   // 1.23.414 我的书架管理页
    @State private var showRecentAll = false     // 1.23.414 最近上架查看全部页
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
            if light { EbookCreamBackground() } else { TimeMeshBackground() }   // 1.23.413 奶油暖底照定版图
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
                    } else {
                        continueSection
                        if light {
                            ebookShelf(all) { showShelfManage = true }
                            ebookRecent(all) { showRecentAll = true }
                        } else {
                            recentSection(all) { withAnimation { proxy.scrollTo("all", anchor: .top) } }
                        }
                        allSection(all).id("all")
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 120)
            }
            .scrollIndicators(.hidden)
            }
            .refreshable { store.rescanAll(kind) }      // 1.23.190 下拉 = 重新扫描阅读库（右上角菜单去掉了）
            .sheet(isPresented: $showImport) { ReadingImportSheet().sheetSize623(.fixed) }
            .sheet(isPresented: $showAdd) { ReadingAddSheet(kind: kind).sheetSize623(.large) }
            .hideTopEdge()
        }
        .foregroundStyle(fg)
        .modifier(EbookLightScheme(on: light))
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $series) { b in EbookBookDetailView(bookId: b.id) }   // 1.23.415 电子书书籍主页
        .navigationDestination(isPresented: $moreRecent) { ReadingRecentGrid(kind: kind) }
        .navigationDestination(isPresented: $showShelfManage) { EbookShelfManageView() }
        .navigationDestination(isPresented: $showRecentAll) { EbookRecentAllView() }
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
                // 1.23.413 电子书：日期 + 问候衬线大标题，无搜索标识
                VStack(alignment: .leading, spacing: 4) {
                    Text(Self.dateLine).font(.footnote.weight(.medium)).foregroundStyle(Self.amber)
                    Text(Self.greeting).font(.system(size: 32, weight: .semibold, design: .serif)).lineLimit(1).minimumScaleFactor(0.8)
                    Text("今天也留一点时间给自己。").font(.subheadline).foregroundStyle(sub)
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
            .accessibilityLabel("添加书籍")
            .hit44(2)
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
            // 1.23.413 电子书：继续阅读大玻璃卡 + 阅读目标 / 本周（真实进度，不写假分钟）
            if let first = list.first {
                VStack(alignment: .leading, spacing: 12) {
                    lightHeader("继续阅读", trailing: "全部") { moreRecent = true }
                    Button { tapBook(first.0, resume: true) } label: { ebookContinueCard(first.0, first.1) }
                        .buttonStyle(.plain)
                        .lockedContextMenu { bookMenu(first.0) }
                    ebookGoalRow(first.1)
                }
            } else if let b = store.list(.ebook).sorted(by: { $0.added > $1.added }).first {
                VStack(alignment: .leading, spacing: 12) {
                    lightHeader("继续阅读", trailing: "全部") { moreRecent = true }
                    Button { openCard(b) } label: { ebookContinueCard(b, ReadProgress()) }
                        .buttonStyle(.plain)
                        .lockedContextMenu { bookMenu(b) }
                    ebookGoalRow(nil)
                }
            }
        }
    }


    private func lightHeader(_ t: String, sub: String? = nil, trailing: String? = nil, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(alignment: .firstTextBaseline) {
                VStack(alignment: .leading, spacing: 2) {
                    Text(t).font(.system(size: 22, weight: .semibold, design: .serif))
                    if let sub { Text(sub).font(.caption).foregroundStyle(self.sub) }
                }
                Spacer()
                if let trailing { Text(trailing).font(.subheadline).foregroundStyle(self.sub) }
                Image(systemName: "chevron.right").font(.caption.weight(.semibold)).foregroundStyle(self.sub)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .padding(.horizontal, 16)
    }

    static let amber = Color(red: 0.85, green: 0.52, blue: 0.18)
    static var greeting: String {
        switch Calendar.current.component(.hour, from: Date()) {
        case 5..<11: return "早上好，阅读者"
        case 11..<14: return "中午好，阅读者"
        case 14..<18: return "下午好，阅读者"
        case 18..<23: return "晚上好，阅读者"
        default: return "夜深了，阅读者"
        }
    }
    static var dateLine: String {
        let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "M月d日 EEEE"
        return f.string(from: Date())
    }

    private func ebookContinueCard(_ b: ReadBook, _ p: ReadProgress) -> some View {
        let pct = min(1, max(0, p.percent))
        return HStack(alignment: .top, spacing: 16) {
            ReadingCoverView(book: b).frame(width: 104, height: 156)
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .overlay(alignment: .leading) { Rectangle().fill(.black.opacity(0.18)).frame(width: 5) }
                .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                .shadow(color: .black.opacity(0.25), radius: 10, x: 0, y: 6)
            VStack(alignment: .leading, spacing: 8) {
                Text(p.percent > 0 ? "正在读 · 已读 \(Int((pct * 100).rounded()))%" : "最近上架 · 还未开始")
                    .font(.caption.weight(.medium)).foregroundStyle(sub)
                    .padding(.horizontal, 9).frame(height: 24)
                    .background(Capsule().fill(.white.opacity(0.55)))
                Text(ReadingMeta.displayTitle(b)).font(.system(size: 24, weight: .semibold, design: .serif))
                    .lineLimit(2).minimumScaleFactor(0.75)
                if let a = b.author, !a.isEmpty {
                    Text(a).font(.subheadline).foregroundStyle(sub).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 4)
                Capsule().fill(Color.black.opacity(0.10)).frame(height: 4)
                    .overlay(alignment: .leading) {
                        GeometryReader { g in Capsule().fill(Self.amber).frame(width: max(4, g.size.width * pct)) }
                    }
                HStack {
                    Text("已读 \(Int((pct * 100).rounded()))%").font(.caption).foregroundStyle(sub)
                    Spacer()
                    Text(p.percent >= 0.999 ? "已读完" : "还剩 \(Int(((1 - pct) * 100).rounded()))%").font(.caption).foregroundStyle(sub)
                }
            }
            VStack {
                Spacer()
                Image(systemName: "play.fill").font(.title3).foregroundStyle(Color(white: 0.12))
                    .frame(width: 52, height: 52)
                    .glass(in: Circle(), interactive: true)
                Text("继续 →").font(.caption).foregroundStyle(sub)
            }
        }
        .padding(16)
        .frame(minHeight: 188)
        .background { RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.white.opacity(0.38)) }
        .glass(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
        .padding(.horizontal, 16)
        .contentShape(Rectangle())
    }

    /// 阅读目标环 = 当前在读进度；本周柱 = 本周各天有进度更新的书数（真实数据）
    private func ebookGoalRow(_ p: ReadProgress?) -> some View {
        let pct = min(1, max(0, p?.percent ?? 0))
        let cal = Calendar.current
        let today = cal.startOfDay(for: Date())
        let weekday = (cal.component(.weekday, from: today) + 5) % 7   // 周一=0
        let monday = cal.date(byAdding: .day, value: -weekday, to: today) ?? today
        let days = (0..<7).map { cal.date(byAdding: .day, value: $0, to: monday) ?? monday }
        let counts = days.map { d in store.progress.values.filter { cal.isDate($0.updated, inSameDayAs: d) }.count }
        let peak = max(1, counts.max() ?? 1)
        let streak = Self.readStreak(store.progress.values.map { $0.updated })
        return HStack(alignment: .top, spacing: 12) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 8) {
                    Image(systemName: "target").foregroundStyle(Self.amber)
                    VStack(alignment: .leading, spacing: 1) {
                        Text("阅读目标").font(.headline)
                        Text("今日 · \(Self.dateLine)").font(.caption).foregroundStyle(sub).lineLimit(1).minimumScaleFactor(0.8)
                    }
                }
                HStack(spacing: 14) {
                    ZStack {
                        Circle().stroke(Color.black.opacity(0.08), lineWidth: 10)
                        Circle().trim(from: 0, to: max(0.02, pct))
                            .stroke(Self.amber, style: StrokeStyle(lineWidth: 10, lineCap: .round))
                            .rotationEffect(.degrees(-90))
                        VStack(spacing: 1) {
                            Text("\(Int((pct * 100).rounded()))%").font(.title3.bold())
                            Text("在读进度").font(.caption2).foregroundStyle(sub)
                        }
                    }
                    .frame(width: 92, height: 92)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(p == nil ? "挑一本开始读" : "再读 \(Int(((1 - pct) * 100).rounded()))%").font(.headline).lineLimit(1).minimumScaleFactor(0.8)
                        Text(p == nil ? "书架在下面" : "即可读完这一本").font(.caption).foregroundStyle(sub)
                    }
                }
                if streak > 0 {
                    Label("连续阅读 \(streak) 天", systemImage: "flame.fill")
                        .font(.caption.weight(.medium)).foregroundStyle(Self.amber)
                        .padding(.horizontal, 9).frame(height: 26)
                        .background(Capsule().fill(.white.opacity(0.55)))
                }
            }
            .padding(16)
            .frame(maxWidth: .infinity, alignment: .leading)
            .background { RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.white.opacity(0.38)) }
            .glass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))

            VStack(alignment: .leading, spacing: 10) {
                Text("本周").font(.headline)
                HStack(alignment: .bottom, spacing: 7) {
                    ForEach(0..<7, id: \.self) { i in
                        VStack(spacing: 6) {
                            Text(["一", "二", "三", "四", "五", "六", "日"][i])
                                .font(.caption2).foregroundStyle(i == weekday ? Self.amber : sub)
                            Capsule().fill(counts[i] > 0 ? Self.amber.opacity(0.85) : Color.black.opacity(0.10))
                                .frame(width: 13, height: 22 + 44 * CGFloat(counts[i]) / CGFloat(peak))
                        }
                    }
                }
                .frame(height: 92, alignment: .bottom)
                Text("本周读过 \(counts.reduce(0, +)) 本").font(.caption).foregroundStyle(sub).lineLimit(1).minimumScaleFactor(0.8)
            }
            .padding(16)
            .background { RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.white.opacity(0.38)) }
            .glass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
        .padding(.horizontal, 16)
    }

    static func readStreak(_ dates: [Date]) -> Int {
        let cal = Calendar.current
        var days = Set(dates.map { cal.startOfDay(for: $0) })
        var cursor = cal.startOfDay(for: Date())
        if !days.contains(cursor) {
            guard let y = cal.date(byAdding: .day, value: -1, to: cursor), days.contains(y) else { return 0 }
            cursor = y
        }
        var n = 0
        while days.contains(cursor) {
            n += 1
            guard let prev = cal.date(byAdding: .day, value: -1, to: cursor) else { break }
            cursor = prev
        }
        days.removeAll()
        return n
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

    /// 1.23.413 我的书架：木质层板上立放 2:3 封面（横滑，全部书都在层板上）
    private func ebookShelf(_ all: [ReadBook], toAll: @escaping () -> Void) -> some View {
        let sorted = all.sorted { ReadExt.natural($0.title, $1.title) }
        return VStack(alignment: .leading, spacing: 10) {
            lightHeader("我的书架", sub: "木质层板 · 正在收藏", trailing: "管理", toAll)
            ebookPlank(sorted)
        }
    }

    /// 1.23.413 最近上架：第二层木质层板
    private func ebookRecent(_ all: [ReadBook], toAll: @escaping () -> Void) -> some View {
        let recent = Array(all.sorted { $0.added > $1.added }.prefix(12))
        return VStack(alignment: .leading, spacing: 10) {
            lightHeader("最近上架", sub: "2:3 封面 · 立放陈列", trailing: "查看全部", toAll)
            ebookPlank(recent)
        }
    }

    private func ebookPlank(_ books: [ReadBook]) -> some View {
        VStack(spacing: 0) {
            ScrollView(.horizontal) {
                LazyHStack(alignment: .bottom, spacing: 14) {
                    ForEach(books) { b in
                        Button { openCard(b) } label: {
                            ReadingCoverView(book: b).frame(width: 92, height: 138)
                                .overlay(alignment: .bottom) {
                                    Text(ReadingMeta.displayTitle(b)).font(.caption2.weight(.medium)).foregroundStyle(.white)
                                        .lineLimit(1).minimumScaleFactor(0.7)
                                        .padding(.horizontal, 6).padding(.vertical, 4)
                                        .frame(maxWidth: .infinity)
                                        .background(LinearGradient(colors: [.clear, .black.opacity(0.55)], startPoint: .top, endPoint: .bottom))
                                }
                                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                                .overlay(alignment: .leading) { Rectangle().fill(.black.opacity(0.20)).frame(width: 5) }
                                .overlay(alignment: .trailing) { Rectangle().fill(.white.opacity(0.35)).frame(width: 1.5) }
                                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                                .shadow(color: .black.opacity(0.28), radius: 7, x: 3, y: 5)
                        }
                        .buttonStyle(.plain)
                        .lockedContextMenu { bookMenu(b) }
                    }
                }
                .padding(.horizontal, 20).padding(.top, 6)
            }
            .scrollIndicators(.hidden)
            // 木质层板：暖棕渐变 + 顶面高光 + 下方阴影，书立在板上
            ZStack(alignment: .top) {
                LinearGradient(colors: [Color(red: 0.62, green: 0.42, blue: 0.26),
                                        Color(red: 0.48, green: 0.31, blue: 0.19),
                                        Color(red: 0.36, green: 0.23, blue: 0.14)],
                               startPoint: .top, endPoint: .bottom)
                Rectangle().fill(.white.opacity(0.35)).frame(height: 1.5)
            }
            .frame(height: 14)
            .shadow(color: Color(red: 0.35, green: 0.22, blue: 0.12).opacity(0.45), radius: 8, x: 0, y: 7)
            .padding(.top, -1)
            .allowsHitTesting(false)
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
            Text(kind == .comic ? "全部漫画" : "全部电子书").font(.system(size: 22, weight: .semibold, design: .serif)).padding(.horizontal, 16)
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
        series = b   // 1.23.415 电子书点书进书籍主页，继续阅读在主页里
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
                    Image(uiImage: ui)
                        .resizable()
                        .scaledToFill()
                        .frame(width: g.size.width, height: g.size.height)
                        .clipped()
                }
            }
        }
        .ignoresSafeArea().allowsHitTesting(false).accessibilityHidden(true)
    }
}

struct EbookLightScheme: ViewModifier {
    let on: Bool
    func body(content: Content) -> some View {
        if on { content.environment(\.colorScheme, .light) } else { content }
    }
}

// MARK: - 1.23.414 电子书书架管理 / 最近上架查看全部（照定版图：奶油暖底、2:3 封面、无搜索、不加图中底部菜单）

/// 2:3 书封面格：书脊侧阴影 + 书名/作者居中，管理页带选中圈
private struct EbookGridCell: View {
    let book: ReadBook
    var sub: String? = nil
    var selected: Bool? = nil
    var body: some View {
        VStack(spacing: 6) {
            Color.clear.aspectRatio(2.0 / 3.0, contentMode: .fit)
                .overlay { ReadingCoverView(book: book) }
                .overlay(alignment: .leading) { Rectangle().fill(.black.opacity(0.18)).frame(width: 5) }
                .overlay(alignment: .trailing) { Rectangle().fill(.white.opacity(0.35)).frame(width: 1.5) }
                .clipShape(RoundedRectangle(cornerRadius: 5, style: .continuous))
                .shadow(color: .black.opacity(0.28), radius: 7, x: 3, y: 5)
                .overlay(alignment: .topLeading) {
                    if let selected {
                        Image(systemName: selected ? "checkmark.circle.fill" : "circle")
                            .font(.title3)
                            .foregroundStyle(selected ? ReadingHomeView.amber : .white.opacity(0.9))
                            .background(Circle().fill(selected ? .white : .black.opacity(0.18)))
                            .offset(x: -7, y: -7)
                    }
                }
            Text(ReadingMeta.displayTitle(book)).font(.subheadline.weight(.medium))
                .foregroundStyle(Color(white: 0.10)).lineLimit(1).minimumScaleFactor(0.75)
            if let sub, !sub.isEmpty {
                Text(sub).font(.caption).foregroundStyle(Color(white: 0.48)).lineLimit(1).minimumScaleFactor(0.75)
            }
        }
        .contentShape(Rectangle())
    }
}

/// 筛选胶囊（液态玻璃 2.0，选中琥珀底）
private struct EbookFilterCapsule: View {
    let title: String
    let on: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            Text(title).font(.subheadline.weight(on ? .semibold : .regular))
                .foregroundStyle(Color(white: 0.12))
                .padding(.horizontal, 16).frame(height: 36)
                .background { if on { Capsule().fill(ReadingHomeView.amber.opacity(0.45)) } }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .glass(in: Capsule(), interactive: true)
    }
}

/// 页头：返回玻璃圆钮 + 衬线大标题 + 琥珀点 + 副题，右侧动作
private struct EbookPageHeader<Trailing: View>: View {
    let title: String
    let sub: String
    @ViewBuilder var trailing: () -> Trailing
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left").font(.headline)
                        .foregroundStyle(Color(white: 0.12)).frame(width: 40, height: 40).contentShape(Circle())
                }
                .buttonStyle(.plain)
                .glass(in: Circle(), interactive: true)
                .accessibilityLabel("返回")
                .hit44(2)
                Spacer()
                trailing()
            }
            HStack(alignment: .top, spacing: 6) {
                Text(title).font(.system(size: 34, weight: .semibold, design: .serif))
                    .foregroundStyle(Color(white: 0.08)).lineLimit(1).minimumScaleFactor(0.8)
                Circle().fill(ReadingHomeView.amber).frame(width: 7, height: 7).padding(.top, 8)
            }
            Text(sub).font(.subheadline).foregroundStyle(Color(white: 0.45)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .padding(.horizontal, 16)
    }
}

/// 我的书架管理：多选 + 筛选（全部/在读/已读完/想读）+ 排序 + 底部已选操作条（删除走 removeBook，真实功能）
struct EbookShelfManageView: View {
    @ObservedObject private var store = ReadingStore.shared
    @State private var picked: Set<String> = []
    @State private var filter = 0
    @State private var sort = 0
    @State private var confirmDelete = false
    private let cols = Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: 3)
    private let filters = ["全部", "在读", "已读完", "想读"]
    private let sorts = ["按书名排序", "按上架时间", "按作者排序"]

    private var shown: [ReadBook] {
        let all = store.list(.ebook).filter { b in
            let pct = store.progress[b.id]?.percent ?? 0
            switch filter {
            case 1: return pct > 0 && pct < 0.999
            case 2: return pct >= 0.999
            case 3: return pct <= 0
            default: return true
            }
        }
        switch sort {
        case 1: return all.sorted { $0.added > $1.added }
        case 2: return all.sorted { ReadExt.natural($0.author ?? "", $1.author ?? "") }
        default: return all.sorted { ReadExt.natural($0.title, $1.title) }
        }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            EbookCreamBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    EbookPageHeader(title: "我的书架",
                                    sub: "共 \(store.list(.ebook).count) 本 · 已选 \(picked.count) 本") {
                        Button { picked = picked.count == shown.count ? [] : Set(shown.map { $0.id }) } label: {
                            Text(picked.count == shown.count && !shown.isEmpty ? "取消全选" : "全选")
                                .font(.subheadline).foregroundStyle(Color(white: 0.12))
                                .padding(.horizontal, 18).frame(height: 38).contentShape(Capsule())
                        }
                        .buttonStyle(.plain)
                        .glass(in: Capsule(), interactive: true)
                    }
                    HStack(spacing: 10) {
                        ForEach(filters.indices, id: \.self) { i in
                            EbookFilterCapsule(title: filters[i], on: filter == i) { filter = i }
                        }
                        Spacer(minLength: 4)
                        Menu {
                            ForEach(sorts.indices, id: \.self) { i in
                                Button { sort = i } label: {
                                    if sort == i { Label(sorts[i], systemImage: "checkmark") } else { Text(sorts[i]) }
                                }
                            }
                        } label: {
                            HStack(spacing: 3) {
                                Text(sorts[sort]).font(.subheadline).lineLimit(1).minimumScaleFactor(0.8)
                                Image(systemName: "chevron.down").font(.caption2.weight(.semibold))
                            }
                            .foregroundStyle(Color(white: 0.30))
                        }
                    }
                    .padding(.horizontal, 16)
                    if shown.isEmpty {
                        Text("这个分类下还没有书").font(.subheadline).foregroundStyle(Color(white: 0.48))
                            .frame(maxWidth: .infinity).padding(.top, 40)
                    } else {
                        LazyVGrid(columns: cols, spacing: 22) {
                            ForEach(shown) { b in
                                Button {
                                    if picked.contains(b.id) { picked.remove(b.id) } else { picked.insert(b.id) }
                                } label: {
                                    EbookGridCell(book: b, sub: b.author, selected: picked.contains(b.id))
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, picked.isEmpty ? 40 : 120)
            }
            .scrollIndicators(.hidden)
            .hideTopEdge()
            if !picked.isEmpty {
                HStack(spacing: 18) {
                    Text("已选 \(picked.count) 本").font(.subheadline).foregroundStyle(Color(white: 0.20))
                    Spacer()
                    Button { picked = [] } label: {
                        VStack(spacing: 3) {
                            Image(systemName: "xmark.circle").font(.title3)
                            Text("取消选择").font(.caption2)
                        }
                        .foregroundStyle(Color(white: 0.20))
                    }
                    .buttonStyle(.plain)
                    Button(role: .destructive) { confirmDelete = true } label: {
                        VStack(spacing: 3) {
                            Image(systemName: "trash").font(.title3)
                            Text("删除").font(.caption2)
                        }
                        .foregroundStyle(.red)
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, 22).padding(.vertical, 14)
                .background { Capsule().fill(.white.opacity(0.45)) }
                .glass(in: Capsule())
                .padding(.horizontal, 16).padding(.bottom, 18)
            }
        }
        .foregroundStyle(Color(white: 0.08))
        .modifier(EbookLightScheme(on: true))
        .toolbar(.hidden, for: .navigationBar)
        .alert("从阅读库移除已选的 \(picked.count) 本？", isPresented: $confirmDelete) {
            Button("取消", role: .cancel) {}
            Button("移除", role: .destructive) {
                for b in store.list(.ebook) where picked.contains(b.id) { store.removeBook(b) }
                picked = []
            }
        } message: {
            Text("只从阅读库移除，不删源文件。")
        }
    }
}

/// 最近上架查看全部：按上架时间网格 + 时间筛选，点书打开
struct EbookRecentAllView: View {
    @ObservedObject private var store = ReadingStore.shared
    @State private var open: ReadOpen?
    @State private var series: ReadBook?
    @State private var filter = 0
    private let cols = Array(repeating: GridItem(.flexible(), spacing: 16, alignment: .top), count: 3)
    private let filters = ["全部", "本周上架", "本月上架", "更早"]

    private var shown: [ReadBook] {
        let cal = Calendar.current
        let now = Date()
        return store.list(.ebook).sorted { $0.added > $1.added }.filter { b in
            switch filter {
            case 1: return cal.isDate(b.added, equalTo: now, toGranularity: .weekOfYear)
            case 2: return cal.isDate(b.added, equalTo: now, toGranularity: .month)
            case 3: return !cal.isDate(b.added, equalTo: now, toGranularity: .month)
            default: return true
            }
        }
    }

    private static func addedLine(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "M月d日"
        return f.string(from: d) + " 上架"
    }

    var body: some View {
        ZStack {
            EbookCreamBackground()
            ScrollView {
                VStack(alignment: .leading, spacing: 16) {
                    EbookPageHeader(title: "最近上架",
                                    sub: "共 \(store.list(.ebook).count) 本 · 按上架时间排序") {
                        Text("2:3 封面").font(.caption).foregroundStyle(Color(white: 0.48))
                    }
                    HStack(spacing: 10) {
                        ForEach(filters.indices, id: \.self) { i in
                            EbookFilterCapsule(title: filters[i], on: filter == i) { filter = i }
                        }
                        Spacer(minLength: 0)
                    }
                    .padding(.horizontal, 16)
                    if shown.isEmpty {
                        Text("这个时间段还没有上架的书").font(.subheadline).foregroundStyle(Color(white: 0.48))
                            .frame(maxWidth: .infinity).padding(.top, 40)
                    } else {
                        LazyVGrid(columns: cols, spacing: 22) {
                            ForEach(shown) { b in
                                Button { series = b } label: {   // 1.23.415 进书籍主页
                                    VStack(spacing: 2) {
                                        EbookGridCell(book: b, sub: b.author)
                                        Text(Self.addedLine(b.added)).font(.caption2)
                                            .foregroundStyle(Color(white: 0.55)).lineLimit(1)
                                    }
                                }
                                .buttonStyle(.plain)
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
                .padding(.top, 8)
                .padding(.bottom, 40)
            }
            .scrollIndicators(.hidden)
            .hideTopEdge()
        }
        .foregroundStyle(Color(white: 0.08))
        .modifier(EbookLightScheme(on: true))
        .toolbar(.hidden, for: .navigationBar)
        .navigationDestination(item: $series) { b in EbookBookDetailView(bookId: b.id) }
        .fullScreenCover(item: $open) { o in ReadingReaderHost(open: o) }
    }
}

// MARK: - 1.23.415 电子书书籍主页（照定版图：奶油暖底、大封面 2:3 盖玻璃、继续阅读无播放钮、右上编辑、目录章节旁播放进听书）

struct EbookBookDetailView: View {
    let bookId: String
    @ObservedObject private var store = ReadingStore.shared
    @ObservedObject private var meta = ReadingMeta.shared
    @State private var open: ReadOpen?
    @State private var showMatch = false
    @State private var expandedSummary = false
    @State private var showAllChapters = false
    @Environment(\.dismiss) private var dismiss
    private let ink = Color(white: 0.10)
    private let subInk = Color(white: 0.48)

    var body: some View {
        ZStack(alignment: .top) {
            EbookCreamBackground()
            if let b = store.book(bookId) {
                ScrollView {
                    VStack(alignment: .leading, spacing: 18) {
                        topBar(b)
                        heroCard(b)
                        continueRow(b)
                        progressLine(b)
                        chapterSection(b)
                        Text(footerLine(b)).font(.caption).foregroundStyle(subInk)
                            .frame(maxWidth: .infinity).padding(.top, 4)
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 8)
                    .padding(.bottom, 48)
                }
                .scrollIndicators(.hidden)
                .hideTopEdge()
            } else {
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.left").font(.headline).foregroundStyle(ink)
                            .frame(width: 40, height: 40).contentShape(Circle())
                    }
                    .buttonStyle(.plain).glass(in: Circle(), interactive: true)
                    .accessibilityLabel("返回")
                    .hit44(2)
                    Spacer()
                }
                .padding(.horizontal, 16).padding(.top, 8)
            }
        }
        .foregroundStyle(ink)
        .modifier(EbookLightScheme(on: true))
        .toolbar(.hidden, for: .navigationBar)
        .fullScreenCover(item: $open) { o in ReadingReaderHost(open: o) }
        .sheet(isPresented: $showMatch) {
            if let b = store.book(bookId) { ReadingMatchSheet(book: b).sheetSize623(.fixed) } // 608 无档位短列表补三分之一可上拉
        }
    }

    private func footerLine(_ b: ReadBook) -> String {
        [b.author, ReadingMeta.displayTitle(b)].compactMap { $0 }.filter { !$0.isEmpty }.joined(separator: " · ")
    }

    private func topBar(_ b: ReadBook) -> some View {
        HStack {
            Button { dismiss() } label: {
                Image(systemName: "chevron.left").font(.headline).foregroundStyle(ink)
                    .frame(width: 40, height: 40).contentShape(Circle())
            }
            .buttonStyle(.plain).glass(in: Circle(), interactive: true)
            .accessibilityLabel("返回")
            .hit44(2)
            Spacer()
            Text("书籍详情").font(.subheadline.weight(.medium)).foregroundStyle(Color(white: 0.35))
            Spacer()
            Menu {
                Button { meta.retry(b) } label: { Label("重试在线补全", systemImage: "arrow.clockwise") }
                Button { showMatch = true } label: { Label("手动匹配信息", systemImage: "magnifyingglass") }
                Divider()
                Button { store.clearProgress(b.id); open = ReadOpen(book: b, chapter: 0) } label: { Label("从头阅读", systemImage: "arrow.counterclockwise") }
                Button { store.markFinished(b) } label: { Label("标为已读完", systemImage: "checkmark.circle") }
                Button { store.clearProgress(b.id) } label: { Label("清除阅读进度", systemImage: "eraser") }
                Divider()
                Button(role: .destructive) { store.removeBook(b); dismiss() } label: { Label("从阅读库移除", systemImage: "trash") }
                if b.sourceId != ReadImported.sid || b.chapters.contains(where: { ($0.sid ?? b.sourceId) != ReadImported.sid }) {
                    Button(role: .destructive) { ReadDeleteCenter.shared.request(b) } label: { Label("删除源文件（网盘上也删）…", systemImage: "trash.slash") }
                }
            } label: {
                Text("编辑").font(.subheadline.weight(.medium)).foregroundStyle(ink)
                    .padding(.horizontal, 18).frame(height: 38).contentShape(Capsule())
            }
            .glass(in: Capsule(), interactive: true)
        }
    }

    private func heroCard(_ b: ReadBook) -> some View {
        let m = meta.meta(b.id)
        let tags = (m?.tags ?? []).map { $0.trimmingCharacters(in: .whitespaces) }.filter { !$0.isEmpty }
        let summary = m?.displaySummary
        return HStack(alignment: .top, spacing: 16) {
            // 大封面 2:3，玻璃框在封面之下略大一圈（液态玻璃 2.0，不折射糊图）
            ZStack {
                RoundedRectangle(cornerRadius: 14, style: .continuous).fill(.white.opacity(0.35))
                    .frame(width: 140, height: 210)
                    .glass(in: RoundedRectangle(cornerRadius: 14, style: .continuous))
                ReadingCoverView(book: b).frame(width: 128, height: 192)
                    .overlay(alignment: .leading) { Rectangle().fill(.black.opacity(0.18)).frame(width: 5) }
                    .overlay(alignment: .trailing) { Rectangle().fill(.white.opacity(0.35)).frame(width: 1.5) }
                    .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
                    .shadow(color: .black.opacity(0.28), radius: 10, x: 3, y: 7)
            }
            VStack(alignment: .leading, spacing: 8) {
                if let first = tags.first {
                    Text(first).font(.caption).foregroundStyle(Color(white: 0.35))
                        .padding(.horizontal, 10).frame(height: 24)
                        .background(Capsule().fill(.white.opacity(0.55)))
                }
                Text(ReadingMeta.displayTitle(b)).font(.system(size: 26, weight: .semibold, design: .serif))
                    .lineLimit(2).minimumScaleFactor(0.75)
                if let a = b.author ?? m?.displayAuthors, !a.isEmpty {
                    Text(a).font(.subheadline).foregroundStyle(subInk).lineLimit(1).minimumScaleFactor(0.8)
                }
                if let sc = m?.score {
                    HStack(spacing: 5) {
                        Image(systemName: "star.fill").foregroundStyle(ReadingHomeView.amber)
                        Text(String(format: "%.1f", sc)).font(.headline)
                        if let v = m?.votes, v > 0 { Text("\(v) 人评分").font(.caption).foregroundStyle(subInk) }
                    }
                }
                if tags.count > 1 {
                    HStack(spacing: 6) {
                        ForEach(Array(tags.dropFirst().prefix(3)), id: \.self) { t in
                            Text(t).font(.caption2).foregroundStyle(Color(white: 0.35)).lineLimit(1)
                                .padding(.horizontal, 8).frame(height: 22)
                                .background(Capsule().fill(.white.opacity(0.5)))
                        }
                    }
                }
                if let summary, !summary.isEmpty {
                    Text(summary).font(.footnote).foregroundStyle(Color(white: 0.28))
                        .lineLimit(expandedSummary ? nil : 4)
                        .onTapGesture { withAnimation(.easeInOut(duration: 0.2)) { expandedSummary.toggle() } }
                    if summary.count > 90 {
                        Button(expandedSummary ? "收起" : "展开") { withAnimation(.easeInOut(duration: 0.2)) { expandedSummary.toggle() } }
                            .font(.caption).foregroundStyle(subInk).buttonStyle(.plain)
                    }
                }
                HStack(spacing: 16) {
                    stat(b.isSeries ? "\(b.chapters.count) 章" : "1 册", "总章节")
                    stat(b.format.badge, "格式")
                    stat(Self.addedLine(b.added), "上架")
                }
                .padding(.top, 2)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(16)
        .background { RoundedRectangle(cornerRadius: 26, style: .continuous).fill(.white.opacity(0.38)) }
        .glass(in: RoundedRectangle(cornerRadius: 26, style: .continuous))
    }

    private func stat(_ v: String, _ k: String) -> some View {
        VStack(alignment: .leading, spacing: 1) {
            Text(v).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.8)
            Text(k).font(.caption2).foregroundStyle(subInk)
        }
    }

    private static func addedLine(_ d: Date) -> String {
        let f = DateFormatter(); f.locale = Locale(identifier: "zh_CN"); f.dateFormat = "M月d日"
        return f.string(from: d)
    }

    private func continueRow(_ b: ReadBook) -> some View {
        let p = store.prog(b.id)
        let done = (p?.percent ?? 0) >= 0.999
        let cur = p.flatMap { pr in b.chapters.indices.contains(pr.chapterIndex(in: b)) ? ReadName.chapterName(b.chapters[pr.chapterIndex(in: b)].title, series: b.title) : nil }
        return Button {
            if done { store.clearProgress(b.id); open = ReadOpen(book: b, chapter: 0) } else { open = ReadOpen(book: b, chapter: nil) }
        } label: {
            VStack(spacing: 2) {
                Text(p == nil ? "开始阅读" : (done ? "重新阅读" : "继续阅读"))
                    .font(.system(size: 20, weight: .semibold, design: .serif)).foregroundStyle(.white)
                if let cur, !cur.isEmpty, !done {
                    Text(cur).font(.system(size: 12)).foregroundStyle(.white).lineLimit(1).minimumScaleFactor(0.8)   // 818 恢复被注释吞的截断+字号锁定（810 副字去 0.85）
                }
            }
            .frame(maxWidth: .infinity).frame(height: 62)
            .background(Capsule().fill(LinearGradient(colors: [Color(red: 0.60, green: 0.41, blue: 0.19), Color(red: 0.63, green: 0.39, blue: 0.13)],   // 810 继续阅读钮橙加深，白字1.98/2.87→4.6
                                                      startPoint: .leading, endPoint: .trailing)))
            .shadow(color: ReadingHomeView.amber.opacity(0.40), radius: 14, x: 0, y: 7)
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    private func progressLine(_ b: ReadBook) -> some View {
        let pct = min(1, max(0, store.prog(b.id)?.percent ?? 0))
        return HStack(spacing: 10) {
            Text("已读 \(Int((pct * 100).rounded()))%").font(.caption).foregroundStyle(subInk)
            Capsule().fill(Color.black.opacity(0.10)).frame(height: 5)
                .overlay(alignment: .leading) {
                    GeometryReader { g in Capsule().fill(ReadingHomeView.amber).frame(width: max(5, g.size.width * pct)) }
                }
            Text(pct >= 0.999 ? "已读完" : "还剩 \(Int(((1 - pct) * 100).rounded()))%").font(.caption).foregroundStyle(subInk)
        }
    }

    private func chapterSection(_ b: ReadBook) -> some View {
        let p = store.prog(b.id)
        let cur = p?.chapterIndex(in: b) ?? 0
        let idx: [Int] = showAllChapters || b.chapters.count <= 5
            ? Array(b.chapters.indices)
            : Array(cur..<min(b.chapters.count, cur + 5))
        return VStack(alignment: .leading, spacing: 12) {
            HStack(alignment: .firstTextBaseline) {
                HStack(alignment: .top, spacing: 5) {
                    Text("目录").font(.system(size: 26, weight: .semibold, design: .serif))
                    Circle().fill(ReadingHomeView.amber).frame(width: 7, height: 7).padding(.top, 6)
                }
                Spacer()
                Text("共 \(b.chapters.count) 章").font(.subheadline).foregroundStyle(subInk)
            }
            VStack(spacing: 0) {
                ForEach(idx, id: \.self) { i in
                    chapterRow(b, p, i)
                    if i != idx.last { Divider().overlay(Color.black.opacity(0.07)).padding(.leading, 58) }
                }
                if b.chapters.count > 5 {
                    Divider().overlay(Color.black.opacity(0.07))
                    Button { withAnimation(.easeInOut(duration: 0.2)) { showAllChapters.toggle() } } label: {
                        HStack(spacing: 5) {
                            Text(showAllChapters ? "收起章节" : "查看全部章节").font(.subheadline)
                            Image(systemName: showAllChapters ? "chevron.up" : "chevron.down").font(.caption.weight(.semibold))
                        }
                        .foregroundStyle(Color(white: 0.35))
                        .frame(maxWidth: .infinity).frame(height: 46).contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
            .padding(.vertical, 6)
            .background { RoundedRectangle(cornerRadius: 24, style: .continuous).fill(.white.opacity(0.38)) }
            .glass(in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        }
    }

    private func chapterRow(_ b: ReadBook, _ p: ReadProgress?, _ i: Int) -> some View {
        let c = b.chapters[i]
        let st = ReadVolume.state(b, p, i)
        let isCur: Bool = { if case .reading = st { return true }; return false }()
        return HStack(spacing: 12) {
            Text("\(i + 1)").font(.subheadline.weight(.semibold)).monospacedDigit()
                .foregroundStyle(isCur ? .white : Color(red: 0.72, green: 0.48, blue: 0.30))
                .frame(width: 36, height: 36)
                .background(RoundedRectangle(cornerRadius: 10, style: .continuous)
                    .fill(isCur ? ReadingHomeView.amber : Color(red: 0.96, green: 0.90, blue: 0.82)))
            VStack(alignment: .leading, spacing: 3) {
                Text(b.isSeries ? ReadName.chapterName(c.title, series: b.title) : ReadingMeta.displayTitle(b))
                    .font(.body).lineLimit(1).minimumScaleFactor(0.8)
                switch st {
                case .reading(let t):
                    Text("正在读 · \(t)").font(.caption2.weight(.medium)).foregroundStyle(.white)
                        .padding(.horizontal, 8).frame(height: 20)
                        .background(Capsule().fill(ReadingHomeView.amber.opacity(0.85)))
                case .read:
                    Text("已读").font(.caption).foregroundStyle(subInk)
                case .unread:
                    Text("未读").font(.caption).foregroundStyle(subInk)
                }
            }
            Spacer(minLength: 6)
            // 章节旁播放钮：打开这一章进阅读器，听书在阅读器里（影视页同款入口）
            Button { open = ReadOpen(book: b, chapter: i) } label: {
                Image(systemName: "play.fill").font(.footnote)
                    .foregroundStyle(isCur ? .white : ReadingHomeView.amber)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(isCur ? ReadingHomeView.amber : Color(red: 0.96, green: 0.90, blue: 0.82)))
                    .contentShape(Circle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("打开这一章")
            .hit44(5)
        }
        .padding(.horizontal, 14).padding(.vertical, 9)
        .background { if isCur { RoundedRectangle(cornerRadius: 16, style: .continuous).fill(ReadingHomeView.amber.opacity(0.16)).padding(.horizontal, 6) } }
        .contentShape(Rectangle())
        .onTapGesture { open = ReadOpen(book: b, chapter: i) }
    }
}
