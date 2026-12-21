import SwiftUI
import PhotosUI
import Speech
import AVFoundation
import Combine

// MARK: - 有声书（1.23.16）
// 书的设置（跳过片头片尾、在首页显示、归档、标记为音乐、从 App 移除）、书签都只存本机：Audiobooks/books.json（1.23.188 前在 Music/）
// 有声书首页：继续收听 / 新增有声书 / 书架。播放页单独一套（AudiobookNowPlayingView）。
// 文字稿：iPhone 本机语音识别（Speech 框架，能离线就离线），需要先把这一章缓存到本机。

@MainActor
final class BookPrefs: ObservableObject {
    static let shared = BookPrefs()
    struct Book: Codable, Equatable {
        var intro: Double = 0
        var outro: Double = 0
        var pinned = false
        var archived = false
        var hidden = false
        var asMusic = false
        /// 音乐里单张专辑「标记为有声书」（1.23.24）
        var asBook = false
    }
    private struct Saved: Codable { var books: [String: Book]; var marks: [String: [Double]] }
    @Published private(set) var books: [String: Book] = [:] { didSet { rebuildSets() } }
    /// 书签：章节 id → 秒
    @Published private(set) var marks: [String: [Double]] = [:]
    private(set) var asMusic: Set<String> = []
    private(set) var asBook: Set<String> = []
    private(set) var hiddenKeys: Set<String> = []

    private nonisolated static var file: URL { AudiobookStore.dir.appendingPathComponent("books.json") }

    private init() {
        ChannelDirs.adopt(ChannelDirs.music.appendingPathComponent("books.json"), Self.file)
        if let d = try? Data(contentsOf: Self.file), let s = try? JSONDecoder().decode(Saved.self, from: d) {
            books = s.books; marks = s.marks
        }
        rebuildSets()
    }

    private func rebuildSets() {
        asMusic = Set(books.filter { $0.value.asMusic }.map(\.key))
        asBook = Set(books.filter { $0.value.asBook }.map(\.key))
        hiddenKeys = Set(books.filter { $0.value.hidden }.map(\.key))
    }

    func get(_ id: String) -> Book { books[id] ?? Book() }

    /// 1.23.555 首页菜单「默认跳过片头片尾」：没单独设过的书用这个默认（0 = 关）
    static var defaultIntro: Double {
        get { UserDefaults.standard.double(forKey: "book.defaultIntro") }
        set { UserDefaults.standard.set(newValue, forKey: "book.defaultIntro") }
    }
    static var defaultOutro: Double {
        get { UserDefaults.standard.double(forKey: "book.defaultOutro") }
        set { UserDefaults.standard.set(newValue, forKey: "book.defaultOutro") }
    }
    /// 这本书实际跳过片头秒数：单独设过用单独的，没设用默认
    func intro(for id: String) -> Double {
        let v = get(id).intro
        return v > 0 ? v : Self.defaultIntro
    }
    func outro(for id: String) -> Double {
        let v = get(id).outro
        return v > 0 ? v : Self.defaultOutro
    }

    func update(_ id: String, _ f: (inout Book) -> Void) {
        var b = get(id)
        let wasGroup = (b.asMusic, b.asBook, b.hidden)
        f(&b)
        books[id] = b == Book() ? nil : b
        persist()
        if wasGroup != (b.asMusic, b.asBook, b.hidden) { MusicStore.shared.regroup() }
    }

    func move(_ old: String, to new: String) {
        guard let b = books.removeValue(forKey: old) else { return }
        books[new] = b
        persist()
    }

    /// 1.23.33：专辑重新归并后，旧 key 上的设置迁到新 key（多张并成一张时开关取「任一开着」）
    func migrate(_ map: [String: String]) {
        var bs = books
        var touched = false
        for (o, n) in map where o != n {
            guard let b = bs.removeValue(forKey: o) else { continue }
            var t = bs[n] ?? Book()
            t.intro = max(t.intro, b.intro); t.outro = max(t.outro, b.outro)
            t.pinned = t.pinned || b.pinned; t.archived = t.archived || b.archived
            t.hidden = t.hidden || b.hidden; t.asMusic = t.asMusic || b.asMusic; t.asBook = t.asBook || b.asBook
            bs[n] = t
            touched = true
        }
        guard touched else { return }
        books = bs
        persist()
    }

    func restoreHidden() {
        for k in hiddenKeys { books[k]?.hidden = false }
        books = books.filter { $0.value != Book() }
        persist()
        MusicStore.shared.regroup()
    }

    func addMark(_ trackId: String, _ sec: Double) {
        var m = marks[trackId] ?? []
        guard !m.contains(where: { abs($0 - sec) < 2 }) else { return }
        m.append(sec); m.sort()
        marks[trackId] = m
        persist()
    }
    func removeMark(_ trackId: String, _ sec: Double) {
        marks[trackId]?.removeAll { $0 == sec }
        if marks[trackId]?.isEmpty == true { marks[trackId] = nil }
        persist()
    }

    private func persist() {
        let s = Saved(books: books, marks: marks)
        let url = Self.file
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
            if let d = try? JSONEncoder().encode(s) { try? d.write(to: url, options: .atomic) }
        }
    }
}

/// 全书进度（按时长算；没时长按章数）
enum BookStats {
    @MainActor static func listened(_ a: MusicAlbum) -> (fraction: Double, remaining: Double, done: Int) {
        let r = MusicResume.shared
        var total = 0.0, heard = 0.0, done = 0
        for t in a.tracks {
            let d = t.duration ?? r.items[t.id]?.dur ?? 0
            total += d
            if r.finished(t.id) { heard += d; done += 1 }
            else if let p = r.items[t.id]?.pos { heard += min(p, d) }
        }
        if total <= 0 { return (a.tracks.isEmpty ? 0 : Double(done) / Double(a.tracks.count), 0, done) }
        return (min(1, heard / total), max(0, total - heard), done)
    }

    /// 1.23.370 播放页实时全书进度：按「前面章节总时长 + 本章已放」/ 全书总时长算，随播放连续动（不可拖）。
    /// 以前红点只按章节序号（第 1 章整章钉在顶端）、百分比读每 5 秒静默保存的位置且取整，长书听几章都显示 0%。
    /// 没时长的章节用已知章节平均时长估（当前章用播放器实时时长），保证总时长稳定、进度不跳。
    @MainActor static func live(_ a: MusicAlbum, idx: Int, elapsed: Double, chapterDuration: Double) -> (fraction: Double, remaining: Double) {
        let idx: Int = min(max(idx, 0), max(a.tracks.count - 1, 0))
        let r = MusicResume.shared
        var known: [Double] = []
        for (i, t) in a.tracks.enumerated() {
            let d: Double = t.duration ?? r.items[t.id]?.dur ?? (i == idx ? chapterDuration : 0)
            if d > 0 { known.append(d) }
        }
        let avg: Double = known.isEmpty ? 0 : known.reduce(0, +) / Double(known.count)
        var total = 0.0, before = 0.0, curDur = 0.0
        for (i, t) in a.tracks.enumerated() {
            var d: Double = t.duration ?? r.items[t.id]?.dur ?? 0
            if i == idx, chapterDuration > 0 { d = chapterDuration }
            if d <= 0 { d = avg }
            total += d
            if i < idx { before += d }
            if i == idx { curDur = d }
        }
        guard total > 0 else {
            let f: Double = a.tracks.isEmpty ? 0 : Double(min(max(idx, 0), a.tracks.count)) / Double(a.tracks.count)
            return (f, 0)
        }
        let pos: Double = before + min(max(elapsed, 0), curDur > 0 ? curDur : max(elapsed, 0))
        let f: Double = min(1, max(0, pos / total))
        return (f, max(0, total - pos))
    }

    /// 全书百分比文字：长书每章不到 1%，取整会长期显示 0%，所以带小数（<1% 两位、其余一位）
    static func percentText(_ fraction: Double) -> String {
        let p: Double = min(1, max(0, fraction)) * 100
        return p < 1 ? String(format: "%.2f%%", p) : String(format: "%.1f%%", p)
    }

    /// 继续收听要放的那一章（没听过就第一章）
    @MainActor static func resumeIndex(_ a: MusicAlbum) -> Int {
        BookProgress.resumeIndex(a) ?? 0
    }

    static func hours(_ s: Double) -> String {
        let m = Int(s / 60)
        return m >= 60 ? "\(m / 60) 小时 \(m % 60) 分钟" : "\(m) 分钟"
    }
}

// MARK: - 书的菜单（1.23.555 改底部弹窗 BookSheet555，见 AudiobookSheet555.swift）

/// 编辑标签：书名 / 作者 / 演播 / 年份
struct BookEditSheet: View {
    var book: MusicAlbum
    var done: (String) -> Void
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var author = ""
    @State private var narrator = ""
    @State private var year = ""

    var body: some View {
        NavigationStack {
            Form { Group {
                Section {
                    TextField("书名", text: $title)
                    TextField("作者", text: $author)
                    TextField("演播（不填就不改）", text: $narrator)
                    TextField("年份", text: $year).keyboardType(.numberPad)
                } footer: { Text("只改 App 里的信息，不改网盘上的文件。改过之后重新扫描、读标签都不会覆盖。") }
            }.glassRows() }.glassPage(music: true)
            .navigationTitle("编辑标签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        let id = MusicStore.shared.editBook(book.id, title: title.trimmed.isEmpty ? book.title : title.trimmed,
                                                            author: author.trimmed, narrator: narrator.trimmed, year: Int(year.trimmed))
                        done(id)
                        dismiss()
                    }
                }
            }
            .onAppear {
                title = book.title
                author = book.artist == "未知歌手" ? "" : book.artist
                let ns = Set(book.tracks.map(\.artist)).subtracting(["未知歌手", book.artist])
                narrator = ns.count == 1 ? ns.first! : ""
                year = book.year.map(String.init) ?? ""
            }
        }
    }
}

/// 从相册换书的封面
struct BookCoverPhotoPicker: ViewModifier {
    @Binding var isPresented: Bool
    var bookId: String
    @State private var item: PhotosPickerItem?
    func body(content: Content) -> some View {
        content
            .photosPicker(isPresented: $isPresented, selection: $item, matching: .images)
            .onChange(of: item) { _, it in
                guard let it else { return }
                Task {
                    if let d = try? await it.loadTransferable(type: Data.self) {
                        _ = MusicStore.shared.setAlbumCover(bookId, data: d, manual: true)
                        MusicPlayer.shared.refreshInfo(MusicStore.allTracks.filter { $0.albumKey == bookId })
                    }
                    item = nil
                }
            }
    }
}

/// 这本书的信息
struct BookInfoSheet: View {
    var book: MusicAlbum
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        let st = BookStats.listened(book)
        let total = book.tracks.compactMap(\.duration).reduce(0, +)
        let narr = Set(book.tracks.map(\.artist)).subtracting(["未知歌手"]).sorted().joined(separator: "、")
        let src = book.tracks.first.map { MusicMeta.sourceName($0) } ?? ""
        let fmts = Set(book.tracks.map { $0.file.ext.uppercased() }).sorted().joined(separator: "、")
        let vols = Set(book.tracks.compactMap(\.disc)).count
        NavigationStack {
            List { Group {
                Section {
                    HStack(spacing: 14) {
                        MusicCover(cover: book.cover, size: 78, corner: 8)
                        VStack(alignment: .leading, spacing: 4) {
                            Text(book.title).font(.system(size: 15, weight: .semibold))
                            if book.artist != "未知歌手" { Text(book.artist).foregroundStyle(.secondary) }
                        }
                    }
                }
                Section {
                    if !narr.isEmpty { LabeledContent("演播", value: narr) }
                    if let y = book.year { LabeledContent("年份", value: String(y)) }
                    LabeledContent("章节", value: "\(book.tracks.count) 章" + (vols > 1 ? "，分 \(vols) 季 / 卷" : ""))
                    if total > 0 { LabeledContent("总时长", value: BookStats.hours(total)) }
                    LabeledContent("已听", value: "\(Int(st.fraction * 100))%，听完 \(st.done) 章")
                    if st.remaining > 0 { LabeledContent("剩余", value: "约 " + BookStats.hours(st.remaining)) }
                    if !src.isEmpty { LabeledContent("来源", value: src) }
                    if !fmts.isEmpty { LabeledContent("格式", value: fmts) }
                }
            }.glassRows() }.glassPage(music: true)
            .navigationTitle("这本书信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
}

// MARK: - 有声书首页（1.23.272 按用户的 Ting 录屏改版）
// 问候 → 继续收听大卡片 → 今日已听 / 连续天数 → 最近导入 → 我的书库（排序、筛选、三列）→ 文件夹提示。
// 1.23.409 上方搜索标识取消，搜索改走下方菜单（只搜有声书，见 AudiobookSearchView）。
// 1.23.520 主页收成基本一屏：继续收听横向紧凑卡、我的书库只列一行，超出出「显示更多」进全部书库页。
// 1.23.412 右上角加号取消（已有文件源，导入面板一并删）；文件夹自动扫描照旧。
// 1.23.411 显示更多后的我的书架页照定版图：三列大封面盖透明玻璃框、书名白分类浅灰、细进度线+未开始/已听百分比，
// 标题「我的有声书 / 共N部·继续收听」在右上方对齐返回键，内容往上不留太多空间，无顶部分类/全部、无底部显示更多。
// 背景（AudiobookHomeBackdrop）在 MusicView 有声书分支里铺；1.23.447 中性深海军蓝，不随封面变色。

struct AudiobookRecent: Identifiable {
    let book: MusicAlbum
    let at: Date
    var id: String { book.id }
}

struct AudiobookHome: View {
    var books: [MusicAlbum]
    /// 1.23.410 true = 「显示更多」推入的全部书库页（只列书库、整屏海军蓝背景）；false = 有声书主页（书库只列两排）
    var fullLibrary = false
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var bookStore = MusicStore.books
    @ObservedObject private var prefs = BookPrefs.shared
    @ObservedObject private var resume = MusicResume.shared
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var user = MusicUserData.shared
    @AppStorage("book.shelfSort") private var sort = 0
    @State private var showArchived = false
    @State private var edit: MusicAlbum?
    @State private var coverFor: String?
    @State private var pickPhoto = false
    @State private var filter: AudiobookFilter = .all
    @Environment(\.horizontalSizeClass) private var hSize442
    @Environment(\.dismiss) private var dismiss539
    @State private var shelfWidth442: CGFloat = 0

    /// 1.23.442 书架列数按实测宽算：手机 3 列原样；regular 宽屏按每格约 150 多列
    /// （原来按 isPad 定死 6 列，分屏窄窗口也 6 列挤成小格）；分屏变窄自动回 3 列
    private var colCount442: Int {
        guard hSize442 == .regular, shelfWidth442 >= 560 else { return 3 }
        return max(3, Int((shelfWidth442 + 12) / 162))
    }
    private var cols: [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: 10, alignment: .top), count: colCount442)
    }
    /// 1.23.520 首页一屏缩放：440x956 为 1，矮屏等比收（下限 0.72，避免字和封面缩没）
    private var compactK: CGFloat { min(1, max(0.72, Device.windowSize.height / 956)) }
    /// 继续收听封面：手机 106（原 176），regular 宽屏 132；矮屏随 compactK 收
    private var heroSide: CGFloat { (hSize442 == .regular && shelfWidth442 >= 560 ? 132 : 106) * compactK }

    init(books: [MusicAlbum], fullLibrary: Bool = false, initialFilter: AudiobookFilter = .all, initialArchived: Bool = false) {
        self.books = books
        self.fullLibrary = fullLibrary
        _filter = State(initialValue: initialFilter)
        _showArchived = State(initialValue: initialArchived)
    }

    /// 全部书库页用曲库现算的书（编辑 / 归档 / 删除后立刻刷新）；主页用父页传进来的
    private var liveBooks: [MusicAlbum] { fullLibrary ? store.books(.audiobook) : books }

    /// 1.23.411 我的书架页右上标题的部数（与当前归档状态一致）
    private var shelfCount: Int { shelfBooks().count }

    var body: some View {
        let hero: MusicAlbum? = heroBook()
        let accent: Color = AudiobookTheme.accent
        Group {
            if fullLibrary {
                // 1.23.411 我的书架页照定版图：背景 447 中性海军蓝，标题在右上方对齐返回键，
                // 内容往上不留太多空间，无顶部分类/全部、无底部显示更多
                // 1.23.539 右上标题胶囊改自绘顶栏：系统工具栏宽胶囊右边缘被屏幕切掉，
                // 自绘后左右边距同为 16、文字内边距 16，胶囊完整落屏内与返回键平齐
                VStack(spacing: 0) {
                    HStack(alignment: .center, spacing: 12) {
                        Button { dismiss539() } label: {
                            Image(systemName: "chevron.left")
                                .font(.system(size: 16, weight: .semibold)).foregroundStyle(Color.white)
                                .frame(width: 44, height: 44)
                                .musicGlassCircle()
                        }
                        .buttonStyle(.plain)
                        .accessibilityLabel("返回")
                        Spacer(minLength: 0)
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("我的有声书").font(.system(size: 17, weight: .bold)).foregroundStyle(Color.white)
                            Text("共 \(shelfCount) 部 · \(showArchived ? "已归档" : "继续收听")")
                                .font(.system(size: 11.5)).foregroundStyle(Color.white.opacity(0.62))
                        }
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                        .padding(.horizontal, 16)
                        .padding(.vertical, 7)
                        .frame(maxWidth: 220, alignment: .trailing)
                        .musicGlassCapsule()
                    }
                    .padding(.horizontal, 16)
                    .padding(.top, 6)   // 626 安全区顶+6、左右16
                    .padding(.bottom, 8)
                    ScrollView {
                        fullShelfSection(accent)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 120)
                            .frame(maxWidth: 900)
                            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
                                if abs(w - shelfWidth442) > 0.5 { shelfWidth442 = w }
                            }
                            .frame(maxWidth: .infinity)
                    }
                    .scrollIndicators(.hidden)
                }
                .background { AudiobookHomeBackdrop() }
                .environment(\.colorScheme, .dark)
                .foregroundStyle(Color.white)
                .navigationTitle("")
                .navigationBarTitleDisplayMode(.inline)
                .navigationBarBackButtonHidden(true)
                .toolbarBackground(.hidden, for: .navigationBar)
            } else {
                // 1.23.520 一屏预算（440x956，内容区约 624pt）：问候28 + 继续142 + 今日/连续40
                // + 最近导入88 + 我的书库286 + 区块间距40；顶部通道下约119pt 起、迷你播放器约800pt，
                // 内容约765pt 结束，不上下滑。文件夹提示只在空库时出现，非空不占一屏高度。
                VStack(alignment: .leading, spacing: 10 * compactK) {
                    header()
                    if let h = hero { continueCard(h, accent: accent) }
                    AudiobookStatChips(accent: accent, compactK: compactK, books: books)
                    recentSection(accent)
                    librarySection(accent)
                    if books.isEmpty { hintCard }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
                    if abs(w - shelfWidth442) > 0.5 { shelfWidth442 = w }
                }
            }
        }
        .onAppear { Task { await AudiobookTint.shared.update(hero?.cover) } }
        .onChange(of: hero?.cover) { _, c in Task { await AudiobookTint.shared.update(c) } }
        .sheet(item: $edit) { b in BookEditSheet(book: b) { _ in }.sheetSize623(.large) }
        .modifier(BookCoverPhotoPicker(isPresented: $pickPhoto, bookId: coverFor ?? ""))
        .task { await AudiobookImport.autoCheck() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await AudiobookImport.autoCheck() }
        }
    }

    // MARK: 数据

    /// 正在放的那本；没有就是最近听过、还没听完的那本
    private func heroBook() -> MusicAlbum? {
        if let cur = player.current, let b = books.first(where: { $0.id == cur.albumKey }) { return b }
        var best: MusicAlbum?
        var bestAt: Date = .distantPast
        for b in books {
            let p = prefs.get(b.id)
            if p.archived { continue }
            guard p.pinned || status(b) == .listening else { continue }
            let at: Date = resume.lastPlayed(b.tracks.map(\.id)) ?? .distantPast
            if best == nil || at > bestAt {
                best = b
                bestAt = at
            }
        }
        return best
    }

    private func status(_ b: MusicAlbum) -> AudiobookFilter {
        if b.tracks.isEmpty { return .notStarted }
        if b.tracks.allSatisfy({ resume.finished($0.id) }) { return .finished }
        if b.tracks.contains(where: { resume.items[$0.id] != nil }) { return .listening }
        return .notStarted
    }

    private func recentBooks() -> [AudiobookRecent] {
        var out: [AudiobookRecent] = []
        for b in books {
            if let d = b.tracks.compactMap(\.added).max() { out.append(AudiobookRecent(book: b, at: d)) }
        }
        out.sort { $0.at > $1.at }
        return Array(out.prefix(12))
    }

    private func shelfBooks() -> [MusicAlbum] {
        var bs: [MusicAlbum] = liveBooks.filter { prefs.get($0.id).archived == showArchived }
        if filter == .favorite {
            bs = bs.filter { !$0.tracks.isEmpty && $0.tracks.allSatisfy { user.isFavorite($0.id) } }
        } else if filter != .all { bs = bs.filter { status($0) == filter } }
        return sorted(bs)
    }

    private func sorted(_ bs: [MusicAlbum]) -> [MusicAlbum] {
        switch sort {
        case 1: return bs.sorted { ($0.tracks.compactMap(\.added).max() ?? .distantPast) > ($1.tracks.compactMap(\.added).max() ?? .distantPast) }
        case 2: return bs.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        default: return bs.sorted { (resume.lastPlayed($0.tracks.map(\.id)) ?? .distantPast) > (resume.lastPlayed($1.tracks.map(\.id)) ?? .distantPast) }
        }
    }

    /// 1.23.555 长按有声书改底部弹窗（原 contextMenu BookMenu 18 项滚动）
    private func showBookSheet555(_ b: MusicAlbum) {
        BookSheet555Center.shared.show(.init(
            book: b,
            onEdit: { edit = b },
            onCover: { coverFor = b.id; pickPhoto = true }))
    }

    // MARK: 顶部：问候（1.23.409 搜索标识取消走下方搜索；1.23.412 右上角加号取消，已有文件源）

    @ViewBuilder private func header() -> some View {
        Text(AudiobookText.greeting()).font(.system(size: max(20, 23 * compactK), weight: .bold)).lineLimit(1)
            .frame(height: max(24, 28 * compactK), alignment: .leading)
    }

    // MARK: 继续收听

    private func continueCard(_ b: MusicAlbum, accent: Color) -> some View {
        let st = BookStats.listened(b)
        let isCur: Bool = player.current?.albumKey == b.id
        let chapter: Int = chapterNumber(b, isCur: isCur)
        let remain: String = remainText(b, fraction: st.fraction, remaining: st.remaining)
        return HStack(alignment: .center, spacing: 12 * compactK) {
            heroCover(b)
            VStack(alignment: .leading, spacing: 6 * compactK) {
                Text("继续收听").font(.system(size: 11.5, weight: .semibold)).foregroundStyle(accent)
                heroInfo(b, playing: isCur && player.playing)
                AudiobookBar(value: st.fraction, color: accent, height: 4)
                HStack {
                    Text("第 \(chapter) 章")
                    Spacer()
                    Text(remain)
                }
                .font(.system(size: 11.5)).foregroundStyle(Color.white.opacity(0.78)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(12 * compactK)
        .musicGlass(20)
        .animation(.easeInOut(duration: 0.45), value: b.id)
        .onLongPressGesture(minimumDuration: 0.45) { showBookSheet555(b) }
    }

    private func heroCover(_ b: MusicAlbum) -> some View {
        NavigationLink(value: BookZoom.route(b.id, "bcont", cover: b.cover)) {
            AudiobookCoverGlass(corner: 12, inset: 6, live: true) {
                MusicCover(cover: b.cover, size: heroSide, corner: 12, gen: (b.title, b.artist))
                    .bookZoomSource(BookZoom.src(b.id, "bcont"), corner: 12)
                    .id(b.id)
                    .transition(.opacity)
            }
            .shadow(color: Color.black.opacity(0.4), radius: 12, y: 6)
        }
        .buttonStyle(.plain)
    }

    private func heroInfo(_ b: MusicAlbum, playing: Bool) -> some View {
        HStack(alignment: .center, spacing: 12) {
            NavigationLink(value: BookZoom.route(b.id, "bcont", cover: b.cover)) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(b.title).font(.system(size: max(14, 16 * compactK), weight: .bold)).lineLimit(1).minimumScaleFactor(0.75)
                    Text(AudiobookText.author(b)).font(.system(size: 11.5)).foregroundStyle(Color.white.opacity(0.78)).lineLimit(1).minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { playHero(b) } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 17)).foregroundStyle(Color.white)
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 42 * compactK, height: 42 * compactK)
                    .background {
                        MusicGlassSurface(shape: Circle(), tint: (playing ? AudiobookTheme.pink : AudiobookTheme.glassTint).opacity(0.50), glow: true, interactive: true)
                    }
            }
            .buttonStyle(.plain)
            .accessibilityLabel(playing ? "暂停" : "播放")
        }
    }

    private func playHero(_ b: MusicAlbum) {
        if player.current?.albumKey == b.id {
            player.toggle()
        } else {
            player.play(b.tracks, start: BookStats.resumeIndex(b))
        }
    }

    private func chapterNumber(_ b: MusicAlbum, isCur: Bool) -> Int {
        if isCur, let cur = player.current, let i = b.tracks.firstIndex(where: { $0.id == cur.id }) { return i + 1 }
        let last: Int = max(b.tracks.count - 1, 0)
        return min(BookStats.resumeIndex(b), last) + 1
    }

    private func remainText(_ b: MusicAlbum, fraction: Double, remaining: Double) -> String {
        if remaining > 0 { return AudiobookText.remaining(remaining) }
        if fraction >= 1 { return "已听完" }
        return "共 \(b.tracks.count) 章"
    }

    // MARK: 最近导入

    @ViewBuilder private func recentSection(_ accent: Color) -> some View {
        let list: [AudiobookRecent] = recentBooks()
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 6 * compactK) {
                HStack(alignment: .firstTextBaseline) {
                    Text("最近导入").font(.system(size: max(14, 16 * compactK), weight: .bold))
                    Spacer()
                    Text("\(list.count) 本").font(.system(size: 12)).foregroundStyle(.secondary)
                }
                ScrollView(.horizontal) {
                    LazyHStack(spacing: 10) {
                        ForEach(list) { item in recentCard(item.book, at: item.at, accent: accent) }
                    }
                    .scrollTargetLayout()
                    .padding(.horizontal, 16)
                }
                .scrollTargetBehavior(.viewAligned)
                .scrollIndicators(.hidden)
                .padding(.horizontal, -16)
            }
        }
    }

    private func recentCard(_ b: MusicAlbum, at: Date, accent: Color) -> some View {
        let isNew: Bool = Date().timeIntervalSince(at) < 7 * 86400
        let files: Int = Set(b.tracks.map(\.file.id)).count
        let line: String = AudiobookText.ago(at) + " · \(files) 个文件"
        return NavigationLink(value: BookZoom.route(b.id, "bnew", cover: b.cover)) {
            HStack(spacing: 12) {
                AudiobookCoverGlass(corner: 10, inset: 4, live: true) {
                    MusicCover(cover: b.cover, size: 44 * compactK, corner: 8, gen: (b.title, b.artist))
                        .bookZoomSource(BookZoom.src(b.id, "bnew"), corner: 10)
                }
                .overlay(alignment: .topTrailing) { if isNew { newBadge(accent) } }
                VStack(alignment: .leading, spacing: 2) {
                    Text(b.title).font(.system(size: 11.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    Text(AudiobookText.author(b)).font(.system(size: 11.5)).foregroundStyle(Color.white.opacity(0.78)).lineLimit(1).minimumScaleFactor(0.8)
                    Text(line).font(.system(size: 11.5)).foregroundStyle(Color.white.opacity(0.78)).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
            }
            .padding(8 * compactK)
            .frame(width: 192, height: max(58, 62 * compactK), alignment: .leading)
            .musicGlass(16)
        }
        .buttonStyle(.plain)
        .onLongPressGesture(minimumDuration: 0.45) { showBookSheet555(b) }
    }

    private func newBadge(_ accent: Color) -> some View {
        Text("新").font(.caption2.bold()).foregroundStyle(Color.black)
            .padding(.horizontal, 6).padding(.vertical, 2)
            .background(accent, in: Capsule())
            .offset(x: 6, y: -6)
    }

    // MARK: 我的书库

    private func librarySection(_ accent: Color, full: Bool = false) -> some View {
        let shelf: [MusicAlbum] = shelfBooks()
        // 1.23.520 主页书库只列一行（iPhone 三列 = 3 本），超出出「显示更多」；全部书库页列全部
        let shown: [MusicAlbum] = full ? shelf : Array(shelf.prefix(colCount442))
        return VStack(alignment: .leading, spacing: (full ? 10 : 7 * compactK)) {
            HStack(alignment: .firstTextBaseline) {
                Text(showArchived ? "已归档" : "我的书库").font(.system(size: full ? 17.5 : max(14, 16 * compactK), weight: .bold))
                if full {
                    Text("\(shelf.count) 本").font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.78))
                }
                Spacer()
                sortMenu
            }
            filterChips()
            if shelf.isEmpty {
                Text(emptyText).font(.footnote).foregroundStyle(.secondary)
                    .frame(maxWidth: .infinity).padding(.vertical, 30)
            } else {
                LazyVGrid(columns: cols, alignment: .leading, spacing: 12) {
                    ForEach(shown) { b in shelfCard(b, accent: accent, row: full ? "blib" : "bshelf", compact: !full) }
                }
                if !full && shelf.count > shown.count {
                    moreLink(total: shelf.count)
                }
            }
        }
    }

    /// 1.23.411 我的书架页（显示更多之后）：全部书三列大封面，无分类行、无显示更多；
    /// 排序走主页同一偏好，长按菜单 / 编辑 / 归档照旧
    private func fullShelfSection(_ accent: Color) -> some View {
        let shelf: [MusicAlbum] = shelfBooks()
        return Group {
            if shelf.isEmpty {
                Text(emptyText).font(.footnote).foregroundStyle(Color.white.opacity(0.62))
                    .frame(maxWidth: .infinity).padding(.vertical, 30)
            } else {
                LazyVGrid(columns: cols, alignment: .leading, spacing: 14) {
                    ForEach(shelf) { b in shelfCard(b, accent: accent, row: "blib", fullStyle: true) }
                }
            }
        }
    }

    /// 书的分类（流派第一段）；没有流派时退作者 / 章数，不写假分类
    private func categoryText(_ b: MusicAlbum) -> String {
        let raw: String? = b.tracks.compactMap(\.genre).first { !$0.trimmingCharacters(in: .whitespaces).isEmpty }
        let head: String? = raw?.components(separatedBy: CharacterSet(charactersIn: "/／、,，")).first?
            .trimmingCharacters(in: .whitespaces)
        if let head, !head.isEmpty { return head }
        return AudiobookText.author(b)
    }

    /// 1.23.410 显示更多：进全部书库页（带上当前筛选 / 归档状态，排序走同一偏好）
    private func moreLink(total: Int) -> some View {
        NavigationLink {
            AudiobookHome(books: books, fullLibrary: true, initialFilter: filter, initialArchived: showArchived)
        } label: {
            HStack(spacing: 6) {
                Text("显示更多").font(.system(size: 12, weight: .semibold))
                Text("共 \(total) 本").font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.78))
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.78))
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 14)
            .frame(minHeight: 36 * compactK)
            .contentShape(Capsule())
            .musicGlassCapsule(false, tint: AudiobookTheme.glassTint)
        }
        .buttonStyle(.plain)
    }

    private var emptyText: String {
        if showArchived { return "没有归档的书" }
        return filter == .all ? "书架是空的" : (filter == .favorite ? "还没有收藏的书" : "这里还没有书")
    }

    private var sortTitle: String {
        switch sort {
        case 1: return "最近添加"
        case 2: return "书名"
        default: return "最近收听"
        }
    }

    private var sortMenu: some View {
        LockedMenu {
            Picker("排序", selection: $sort) {
                Text("最近收听").tag(0)
                Text("最近添加").tag(1)
                Text("书名").tag(2)
            }
            Button { showArchived.toggle() } label: {
                Label(showArchived ? "回到书架" : "查看已归档", systemImage: "archivebox")
            }
            if !prefs.hiddenKeys.isEmpty {
                Button { prefs.restoreHidden() } label: { Label("恢复从 App 移除的书（\(prefs.hiddenKeys.count)）", systemImage: "arrow.uturn.backward") }
            }
        } label: {
            Text(sortTitle + " ▾").font(.system(size: 12)).foregroundStyle(.secondary)
        }
    }

    private func filterChips() -> some View {
        ScrollView(.horizontal) {
            HStack(spacing: 8) {
                ForEach(AudiobookFilter.allCases) { f in filterChip(f) }
            }
        }
        .scrollIndicators(.hidden)
    }

    private func filterChip(_ f: AudiobookFilter) -> some View {
        let on: Bool = filter == f
        return Button {
            withAnimation(.easeInOut(duration: 0.25)) { filter = f }
        } label: {
            Text(f.title).font(.system(size: 11.5, weight: .medium))
                .foregroundStyle(Color.white)
                .padding(.horizontal, 12).padding(.vertical, 5 * compactK)
                .musicGlassCapsule(on, tint: AudiobookTheme.glassTint)
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func shelfCard(_ b: MusicAlbum, accent: Color, row: String = "bshelf", fullStyle: Bool = false, compact: Bool = false) -> some View {
        let st = BookStats.listened(b)
        let now: Bool = player.current.map { $0.albumKey == b.id } ?? false
        let s: AudiobookFilter = status(b)
        let value: Double = s == .finished ? 1 : st.fraction
        let titleColor: Color = now ? AudiobookTheme.pink : (fullStyle ? Color.white : Color.primary)
        let subColor: Color = Color.white.opacity(fullStyle ? 0.62 : 0.78)
        let statusColor: Color = fullStyle && s != .notStarted ? accent : subColor
        // 1.23.541 全部书库页点封面打不开详情（用户录屏更正）：书架页是同类型 AudiobookHome
        // 递归推入（主页实例→fullLibrary 实例），格子再走 value 路由 MusicRoute.book 时推入被吞/
        // 闪回书架页（同漫画更多页 488 同类）。改直接 NavigationLink 推详情页，不走 value 路由、
        // 不登记 zoom 源（540 的 BookZoomSource540 关闭保留）；主页格子 value+zoom 不变。
        // 详情页补 MusicRouteView 原有的页面标记/宽度探针，作者页等 value 路由仍由栈根登记接。
        if fullStyle {
            NavigationLink {
                MusicBookView(albumId: b.id)
                    .musicWidthProbe()
                    .modifier(MusicPageMark())
            } label: {
                shelfCardLabel(b, accent: accent, row: row, fullStyle: fullStyle, compact: compact,
                               now: now, status: s, value: value, titleColor: titleColor,
                               subColor: subColor, statusColor: statusColor)
            }
            .buttonStyle(.plain)
            .onLongPressGesture(minimumDuration: 0.45) { showBookSheet555(b) }
        } else {
            NavigationLink(value: BookZoom.route(b.id, row, cover: b.cover)) {
                shelfCardLabel(b, accent: accent, row: row, fullStyle: fullStyle, compact: compact,
                               now: now, status: s, value: value, titleColor: titleColor,
                               subColor: subColor, statusColor: statusColor)
            }
            .buttonStyle(.plain)
            .onLongPressGesture(minimumDuration: 0.45) { showBookSheet555(b) }
        }
    }

    private func shelfCardLabel(_ b: MusicAlbum, accent: Color, row: String, fullStyle: Bool, compact: Bool,
                                now: Bool, status s: AudiobookFilter, value: Double,
                                titleColor: Color, subColor: Color, statusColor: Color) -> some View {
            VStack(alignment: .leading, spacing: compact ? 3 : 4) {
                shelfCover(b, now: now, row: row, fullStyle: fullStyle, compact: compact)
                Text(b.title).font(.system(size: fullStyle ? 13.5 : 11.5, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                    .foregroundStyle(titleColor)
                    .padding(.top, fullStyle ? 6 : 3)
                Text(fullStyle ? categoryText(b) : AudiobookText.author(b))
                    .font(.system(size: fullStyle ? 12.5 : 11.5)).foregroundStyle(subColor).lineLimit(1).minimumScaleFactor(0.8)
                AudiobookBar(value: value, color: accent)
                    .padding(.vertical, compact ? 2 : 3)
                Text(statusText(s, value)).font(.system(size: fullStyle ? 12.5 : 11.5)).foregroundStyle(statusColor).lineLimit(1).minimumScaleFactor(0.8)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
    }

    private func shelfCover(_ b: MusicAlbum, now: Bool, row: String = "bshelf", fullStyle: Bool = false, compact: Bool = false) -> some View {
        let corner: CGFloat = fullStyle ? 14 : 10
        return AudiobookCoverGlass(corner: corner, inset: fullStyle ? 6 : compact ? 4 : 5) {
            // 1.23.520 首页一行书库封面定高 106（原三列约129），全部书库页仍按列宽铺满
            MusicCover(cover: b.cover, size: compact ? 106 * compactK : nil, corner: corner, gen: (b.title, b.artist))
                .modifier(BookZoomSource540(enabled: !fullStyle, src: BookZoom.src(b.id, row), corner: corner))
                .overlay { if now { nowOverlay } }
        }
    }

    private var nowOverlay: some View {
        ZStack {
            Color.black.opacity(0.35)
            VStack(spacing: 4) {
                Image(systemName: "waveform").font(.title3)
                Text("正在播放").font(.caption2.weight(.semibold))
            }
            .foregroundStyle(Color.white)
        }
        .clipShape(RoundedRectangle(cornerRadius: 10, style: .continuous))
    }

    private func statusText(_ s: AudiobookFilter, _ fraction: Double) -> String {
        switch s {
        case .finished: return "已听完"
        case .notStarted: return "未开始"
        default: return "\(Int(fraction * 100))% 已听"
        }
    }

    // MARK: 文件夹提示

    private var hintCard: some View {
        HStack(spacing: 14) {
            Image(systemName: "folder.badge.plus").font(.title3).foregroundStyle(Color.white)
                .frame(width: 38, height: 38)
                .background(Color.white.opacity(0.08), in: RoundedRectangle(cornerRadius: 11, style: .continuous))
            Text("把有声书拖进“文件”App 的「Hark 影音 › 有声书」文件夹，也会自动出现在这里")
                .font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.82))
                .multilineTextAlignment(.leading)
                .fixedSize(horizontal: false, vertical: true)
            Spacer(minLength: 0)
        }
        .padding(14)
        .musicGlass(16)
    }
}

// MARK: - 有声书播放页

struct AudiobookNowPlayingView: View {
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var user = MusicUserData.shared
    @ObservedObject private var store = MusicStore.books      // 1.23.188 有声书库（扫描 / 读标签提示）
    @ObservedObject private var musicStore = MusicStore.shared      // 标记为有声书的专辑还在音乐库，变了也要刷新
    @ObservedObject private var prefs = BookPrefs.shared
    @Environment(\.dismiss) private var dismiss
    @State private var scrub: Double?
    @State private var showToc = false
    @State private var showMore555 = false
    @State private var showSleep555 = false
    @State private var playerExpand555: String?
    @State private var pickPhoto555 = false
    @State private var showTranscript = false
    @State private var showInfo = false
    @State private var edit: MusicAlbum?
    @State private var goto: MusicGoto?
    @State private var markNote: String?

    private var statusNote: String? {
        let show: Bool = store.showsNote(.audiobook)
        if show, let s: String = store.scanning { return "正在读取 \(s)" }
        if let n: String = markNote { return n }
        if show { return store.lastResult }
        return nil
    }
    @ObservedObject private var job = TranscriptJob.shared
    @ObservedObject private var podcasts = PodcastStore.shared       // 1.23.267 播客文稿态读节目简介
    /// 1.23.267 播放页挂在 MusicExpandHost 覆盖层里（从迷你条展开）；文稿态放在 MusicExpand（换章、收起再展开都保留）
    private let ex = MusicExpand.shared
    @Environment(\.nowPlayingInOverlay) private var inOverlay
    @Environment(\.nowPlayingCoverHidden) private var coverHidden
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Namespace private var coverNS
    /// 播放页中间显示文字稿（代替封面）
    private var inlineText: Bool { ex.bookText }
    @State private var savedLines: [TranscriptJob.Line] = []

    /// 前景白色，背景 447 中性深海军蓝（覆盖层 / NowPlayingBackdrop 铺）
    private let ink = Color.white

    var body: some View {
        let t = player.current
        let book = bookFor(t)
        let idx: Int = t.flatMap { tr in book?.tracks.firstIndex { $0.id == tr.id } } ?? player.index
        let total: Int = book?.tracks.count ?? player.queue.count
        let st = book.map { BookStats.listened($0) }
        let win = Device.windowSize
        // 一屏放下：封面边长按屏幕高度算，剩下的控件高度大约 600pt
        let side: CGFloat = max(116, min(win.width * 0.50, win.height - 560, 320))
        let dur: Double = max(player.duration, 1)
        let cover: String? = t?.cover ?? book?.cover
        let tid: String = t?.id ?? ""
        let coverKey: String = tid + "|" + (cover ?? "")
        let jobKey: String = tid + (job.running ? "r" : "d")
        mainStack(t, book: book, idx: idx, total: total, st: st, side: side, dur: dur, cover: cover)
        .task(id: coverKey) { if let t { ex.reportBookCover(t.id, cover) } }
        .environment(\.colorScheme, .dark)
        .overlay {
            // 1.23.555 播放页三点 / 目录 / 睡眠定时改底部弹窗（深紫，布局背景不动）
            if showToc, let book {
                TocSheet555(book: book) {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { showToc = false }
                }
            }
            if showSleep555 {
                SleepSheet555(chapterRemaining: max(0, (player.duration - player.elapsed)
                                                   / Double(max(player.bookRate, 0.1)))) {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { showSleep555 = false }
                }
            }
            if showMore555 {
                MusicSheet552(tint: AudiobookSheet555.tint,
                              onClose: { closeMore555() }) {
                    playerSheet555(t, book: book, idx: idx, total: total)
                }
            }
        }
        .modifier(BookCoverPhotoPicker(isPresented: $pickPhoto555, bookId: book?.id ?? ""))
        .sheet(isPresented: $showTranscript) { if let t { TranscriptSheet(track: t).sheetSize623(.fixed) } } // 608 无档位短列表补三分之一可上拉
        .task(id: jobKey) { savedLines = t.flatMap { TranscriptJob.saved($0.id) } ?? [] }
        .sheet(isPresented: $showInfo) { if let book { BookInfoSheet(book: book).sheetSize623(.fixed) } } // 608 无档位短列表补三分之一可上拉
        .sheet(item: $edit) { b in BookEditSheet(book: b) { _ in }.sheetSize623(.large) }
        .sheet(item: $goto) { g in
            NavigationStack {
                MusicRouteView(route: g.route)
                    .navigationDestination(for: MusicRoute.self) { MusicRouteView(route: $0) }
                    .toolbar { ToolbarItem(placement: .topBarLeading) { Button { goto = nil } label: { Image(systemName: "chevron.down") }.accessibilityLabel("收起") } }
            }
            .modifier(MusicDeleteHost())
            .modifier(MusicEditHost())
            .sheetSize623(.large)   // 623 前往页大弹窗
        }
    }

    // MARK: 1.23.267 文稿态 / 共享封面 / 拖动收起

    /// 封面 ⇄ 文稿态：封面缓慢缩到左上 / 放大回去（同音乐 morphCover 的弹簧）；减弱动态效果时只淡入淡出
    private func flip(_ on: Bool) {
        withAnimation(reduceMotion ? .easeInOut(duration: 0.25) : .spring(duration: 0.6, bounce: 0.05)) { ex.bookText = on }
    }

    // 1.23.270 补：主体从 body 拆出（body 只留计算和 sheet）
    @ViewBuilder private func mainStack(_ t: MusicTrack?, book: MusicAlbum?, idx: Int, total: Int, st: (fraction: Double, remaining: Double, done: Int)?, side: CGFloat, dur: Double, cover: String?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // 1.23.267 上半段（顶栏 → 书名）：覆盖层里往下拖收起；进度条 / 音量条在下半段，不和它抢手势
            VStack(alignment: .leading, spacing: 0) {
            topBar(book)

            // 文字稿生成中：顶部一个小胶囊，点一下在封面和文字稿之间切换
            if let t, job.running, job.trackId == t.id {
                Button { flip(!inlineText) } label: {
                    HStack(spacing: 6) {
                        Image(systemName: "waveform").font(.caption)
                        Text("文字稿 · " + job.progressText).font(.caption.weight(.medium)).monospacedDigit()
                        ProgressView().controlSize(.mini).tint(.white)
                    }
                    .padding(.horizontal, 12).padding(.vertical, 6)
                    .musicGlassCapsule()
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 8)
            }

            if inlineText, let t {
                miniHeader(t, book: book, cover: cover)
            } else {
                coverStage(t, book: book, idx: idx, total: total, st: st, side: side, cover: cover)
            }
            }
            .contentShape(Rectangle())
            .gesture(collapseDrag, including: inOverlay ? .all : .subviews)
            .frame(maxHeight: inlineText ? nil : .infinity)

            if inlineText, let t {
                inlinePanel(t)
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                    .transition(.opacity)
            }

            lowerControls(t, idx: idx, dur: dur)
        }
        .padding(.horizontal, 22)
        .foregroundStyle(ink)
        .buttonStyle(.plain)
        .background {
            // 1.23.267 背景改成 NowPlayingBackdrop（447 起书模式中性海军蓝，换章同封面不重淡）；
            // 在覆盖层里由覆盖层画（和展开进度一起淡入），这里只在不在覆盖层时画
            if !inOverlay { NowPlayingBackdrop(track: t, cover: cover, book: true) }
        }
    }

    // 1.23.270 补：顶栏从 body 拆出
    @ViewBuilder private func topBar(_ book: MusicAlbum?) -> some View {
            // 1.23.369 顶栏按钮透明清玻璃圆钮
            HStack(spacing: 14) {
                Button { if inOverlay { ex.collapse() } else { dismiss() } } label: {
                    Image(systemName: "chevron.down").font(.title3.weight(.medium))
                        .frame(width: 36, height: 36).musicGlassCircle()
                }
                .accessibilityLabel("收起播放页").hit44(4)
                Spacer()
                RoutePickerButton(tint: .white).frame(width: 36, height: 36).musicGlassCircle().accessibilityLabel("输出设备").hit44(4)
                if let book {
                    let fav = book.tracks.allSatisfy { user.isFavorite($0.id) }
                    Button { for x in book.tracks where user.isFavorite(x.id) == fav { user.toggleFavorite(x.id) } } label: {
                        Image(systemName: fav ? "heart.fill" : "heart").font(.title3)
                            .foregroundStyle(fav ? AudiobookTheme.pink : ink)
                            .frame(width: 36, height: 36).musicGlassCircle()
                    }
                    .accessibilityLabel(fav ? "取消收藏" : "收藏").hit44(4)
                }
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        showMore555 = true; playerExpand555 = nil
                    }
                } label: {
                    Image(systemName: "ellipsis").font(.title3.weight(.semibold))
                        .frame(width: 36, height: 36).musicGlassCircle()
                }
                .accessibilityLabel("更多").hit44(4)
            }
            .padding(.top, 10)
            .overlay(alignment: .top) {
                // 1.23.267 顶部把手 = 收起（同音乐播放页）；画在顶栏按钮上方的空白里，不改布局、不挡按钮
                if inOverlay {
                    Capsule().fill(Color.white.opacity(0.25)).frame(width: 40, height: 5)
                        .frame(width: 120, height: 18)
                        .contentShape(Rectangle())
                        .onTapGesture { ex.collapse() }
                        .offset(y: -9)
                        .accessibilityLabel("收起播放页")
                        .accessibilityAddTraits(.isButton)
                }
            }
    }

    // 1.23.270 补：下半段（章节名 → 音量）从 body 拆出
    @ViewBuilder private func lowerControls(_ t: MusicTrack?, idx: Int, dur: Double) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            // 章节名 + 上一章 / 下一章
            HStack(spacing: 14) {
                Text("\(idx + 1)").font(.title3.weight(.semibold))
                Rectangle().fill(Color.white.opacity(0.4)).frame(width: 1, height: 18)
                Text(t?.title ?? "").font(.body.weight(.medium)).lineLimit(1)
                Spacer(minLength: 8)
                Button { player.previous() } label: {
                    Image(systemName: "backward.end.fill").font(.body)
                        .frame(width: 36, height: 36).musicGlassCircle()
                }
                .accessibilityLabel("上一章").hit44(4)
                Button { player.next() } label: {
                    Image(systemName: "forward.end.fill").font(.body)
                        .frame(width: 36, height: 36).musicGlassCircle()
                }
                .accessibilityLabel("下一章").hit44(4)
                .padding(.leading, 10)
            }
            .padding(.top, 18)

            // 进度
            MusicClockView { e in
            let cur = scrub ?? e
            // 1.23.542 系统 Slider 在 iOS 26 滑块是巨大白色药丸（占条宽约 1/4 遮轨道），
            // 改自绘：轨道高 6、已播白/未播灰、滑块药丸 24x14，拖动预览松手 seek 不变
            BookProgressBar542(frac: dur > 0 ? min(1, max(0, cur / dur)) : 0,
                               scrubbing: scrub != nil,
                               onScrub: { f in scrub = f * dur },
                               onEnded: {
                                   if let s = scrub { player.seek(s) }
                                   scrub = nil
                               })
            .padding(.top, 10)
            HStack {
                Text(MusicTime.text(cur))
                Spacer()
                Text("本章还剩约 \(max(0, Int((player.duration - cur) / 60 / Double(player.bookRate)))) 分钟")
                Spacer()
                Text("-" + MusicTime.text(max(0, player.duration - cur)))
            }
            .font(.caption).monospacedDigit().foregroundStyle(.white.opacity(0.7))
            }

            // 控制
            // 1.23.369 控制键透明清玻璃，播放键 447 中性蓝灰 tint + 辉光
            HStack {
                Spacer()
                Button { player.seek(max(0, player.elapsed - 15)) } label: {
                    Image(systemName: "gobackward.15").font(.system(size: 21))
                        .frame(width: 48, height: 48).musicGlassCircle()
                }
                .accessibilityLabel("后退15秒")
                Spacer()
                Button { player.toggle() } label: {
                    ZStack {
                        if player.loading { ProgressView().tint(ink) }
                        else { Image(systemName: player.playing ? "pause.fill" : "play.fill").font(.system(size: 23)).foregroundStyle(ink) }
                    }
                    .frame(width: 60, height: 60)
                    .musicGlassCircle(true, tint: AudiobookTheme.glassTint)
                }
                .accessibilityLabel(player.playing ? "暂停" : "播放")
                Spacer()
                Button { player.seek(min(player.duration, player.elapsed + 30)) } label: {
                    Image(systemName: "goforward.30").font(.system(size: 21))
                        .frame(width: 48, height: 48).musicGlassCircle()
                }
                .accessibilityLabel("前进30秒")
                Spacer()
            }
            .padding(.top, 12)

            if let e = player.error { Text(e).font(.footnote).foregroundStyle(.red).lineLimit(2).padding(.top, 4) }
            else if let m = statusNote {
                Text(m).font(.footnote).foregroundStyle(.white.opacity(0.7)).lineLimit(1).padding(.top, 4)
            }

            Rectangle().fill(Color.white.opacity(0.3)).frame(height: 1).padding(.top, 12)

            // 语速 / 定时 / 书签 / 目录 / 文字稿
            // 1.23.369 语速/定时/书签/目录/文字稿透明清玻璃胶囊
            HStack(spacing: 6) {
                LockedMenu { rateMenu } label: { bottomItem(String(format: "%g×", Double(player.bookRate)), "语速").musicGlassCapsule() }
                Spacer(minLength: 2)
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { showSleep555 = true }
                } label: { bottomItem(Image(systemName: "moon.zzz"), sleepText).musicGlassCapsule() }
                Spacer(minLength: 2)
                LockedMenu { bookmarkMenu(t) } label: { bottomItem(Image(systemName: "bookmark"), "书签").musicGlassCapsule() }
                Spacer(minLength: 2)
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { showToc = true }
                } label: { bottomItem(Image(systemName: "list.bullet"), "目录").musicGlassCapsule() }
                Spacer(minLength: 2)
                Button { flip(!inlineText) } label: {
                    bottomItem(Image(systemName: "text.quote"), "文字稿")
                        .foregroundStyle(inlineText ? AudiobookTheme.pink : ink)
                        .musicGlassCapsule(inlineText, tint: AudiobookTheme.pink)
                }
                    .disabled(t == nil)
            }
            .padding(.top, 12)

            HStack(spacing: 10) {
                Image(systemName: "speaker.fill").foregroundStyle(.white.opacity(0.7))
                // 1.23.542 系统音量条（MPVolumeView）iOS 26 滑块巨大药丸遮轨道，换音乐播放页同款
                // M3VolumeBar：轨道高 6 已播白/未播灰、竖杠滑块 5x24（拖动 5x30），读写系统音量不变
                M3VolumeBar().frame(height: 30)
                Image(systemName: "speaker.wave.3.fill").foregroundStyle(.white.opacity(0.7))
            }
            .padding(.top, 10)
            .padding(.bottom, 8)
        }
    }

    // 1.23.270 补：从 body 拆出，避免类型检查超时
    @ViewBuilder private func miniHeader(_ t: MusicTrack, book: MusicAlbum?, cover: String?) -> some View {
                // 1.23.267 文稿态：大封面缩到左上（尺寸 / 左距 / 上下间距同音乐歌词态 LyricsMiniArt），书名在旁边；点小封面 / 书名回到封面
                HStack(spacing: 12) {
                    // 1.23.542 封面+玻璃框一个整体 matchedGeometry（原只有封面登记、玻璃框不在内，
                    // 文稿态小封面又没玻璃框，切过去大框残留原位与小封面双影）；小框 inset 4，总边长仍 66
                    AudiobookCoverGlass(corner: 8, inset: 4, live: true) {
                        coverArt(cover, small: true)
                            .frame(width: LyricsMiniArt.size - 8, height: LyricsMiniArt.size - 8)
                    }
                    .modifier(BookCoverMorph(id: "bookCover", ns: coverNS, on: !reduceMotion))
                        .shadow(color: .black.opacity(0.2), radius: 6, y: 3)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { if ex.bookText { ex.reportCover($0) } }
                        .opacity(coverHidden ? 0 : 1)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(book?.title ?? t.album).font(.headline).lineLimit(1)
                        if let book, book.artist != "未知歌手" { Text(book.artist).font(.subheadline).foregroundStyle(.white.opacity(0.7)).lineLimit(1) }
                    }
                    .transition(.opacity)   // 1.23.542 只淡文字，封面+玻璃框走 matchedGeometry 不叠淡入
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
                .onTapGesture { flip(false) }
                .padding(.leading, max(0, LyricsMiniArt.leading - 22))
                .padding(.top, LyricsMiniArt.top)
                .padding(.bottom, LyricsMiniArt.below)
    }

    @ViewBuilder private func coverStage(_ t: MusicTrack?, book: MusicAlbum?, idx: Int, total: Int, st: (fraction: Double, remaining: Double, done: Int)?, side: CGFloat, cover: String?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            HStack(spacing: 12) {
                Text("正在收听").font(.footnote).tracking(2).foregroundStyle(.white.opacity(0.7))
                Rectangle().fill(Color.white.opacity(0.3)).frame(height: 1)
            }
            .padding(.top, 14)

            Spacer(minLength: 10)

            // 封面和右边「当前章节 … 剩约 x 分钟」上下居中对齐
            HStack(alignment: .center, spacing: 20) {
                // 1.23.369 海报盖一层每边多 8 的透明玻璃框（真 Glass.clear 在封面之下 + 高光边，不折射封面）
                AudiobookCoverGlass(corner: 6, inset: 8, live: true) {
                    coverArt(cover, small: false)
                        .frame(width: side, height: side)
                        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { if !ex.bookText { ex.reportCover($0) } }
                }
                // 1.23.542 玻璃框+封面整体登记 matchedGeometry，与文稿态小框同 id 连续缩放移动，不残留原位
                .modifier(BookCoverMorph(id: "bookCover", ns: coverNS, on: !reduceMotion))
                .shadow(color: .black.opacity(0.35), radius: 14, y: 8)
                .opacity(coverHidden ? 0 : 1)      // 展开 / 收起途中由覆盖层的共享封面代画
                // 1.23.371 点封面切小图+文字稿（同点底部「文字稿」）：不再要求已有文字稿，没生成过的章节也切过去，面板里显示「生成文字稿」
                .contentShape(Rectangle())
                .onTapGesture { if t != nil { flip(true) } }
                VStack(alignment: .leading, spacing: 4) {
                    Text("当前章节").font(.footnote).tracking(1).foregroundStyle(.white.opacity(0.7))
                    Text("\(idx + 1)").font(.system(size: 34, weight: .regular, design: .serif))
                        .minimumScaleFactor(0.4).lineLimit(1)
                    Text("/ \(total)").font(.title3).foregroundStyle(.white.opacity(0.7))
                    bookProgress(book, idx: idx, total: total, st: st, side: side)
                }
                Spacer(minLength: 0)
            }

            Spacer(minLength: 10)

            Text(book?.title ?? t?.album ?? "").font(.system(size: 23, weight: .medium)).tracking(2).lineLimit(1)
                .minimumScaleFactor(0.7)
            if let book, book.artist != "未知歌手" {
                Text(book.artist).font(.subheadline).foregroundStyle(.white.opacity(0.8)).lineLimit(1).padding(.top, 4)
            }

        }
    }

    /// 1.23.370 全书进度红点 + 百分比 + 剩余：只让这一小块跟 MusicClock 重绘（0.25 秒一跳），
    /// 按整本时长实时位置走、不可拖；拖本章进度条时跟 scrub 预览位置。红点细线样式不变。
    @ViewBuilder private func bookProgress(_ book: MusicAlbum?, idx: Int, total: Int, st: (fraction: Double, remaining: Double, done: Int)?, side: CGFloat) -> some View {
        MusicClockView { e in
            let live: (fraction: Double, remaining: Double)? = book.map {
                BookStats.live($0, idx: idx, elapsed: scrub ?? e, chapterDuration: player.duration)
            }
            let f: Double = live?.fraction ?? st?.fraction ?? (total > 1 ? Double(idx) / Double(total - 1) : 0)
            let remaining: Double = live?.remaining ?? st?.remaining ?? 0
            VStack(alignment: .leading, spacing: 4) {
                GeometryReader { g in
                    ZStack(alignment: .top) {
                        Rectangle().fill(Color.white.opacity(0.35)).frame(width: 1)
                        Circle().fill(Color.red.opacity(0.85)).frame(width: 7, height: 7).offset(y: g.size.height * f - 3)
                    }
                    .frame(width: 8)
                }
                .frame(height: max(30, side * 0.28))
                .padding(.vertical, 4)
                if live != nil || st != nil {
                    Text("全书 " + BookStats.percentText(f)).font(.subheadline).foregroundStyle(.white.opacity(0.75)).lineLimit(1)
                    if remaining > 0 {
                        Text("剩约 " + BookStats.hours(remaining)).font(.subheadline).foregroundStyle(.white.opacity(0.75))
                            .lineLimit(2).minimumScaleFactor(0.8)
                    }
                }
            }
        }
    }

    /// 唯一一张封面：1.23.542 起 matchedGeometry 登记在外层玻璃框整体上（大框/小框同 id），
    /// 封面本身不再单独登记，免得封面走了、玻璃框留在原位双影
    @ViewBuilder private func coverArt(_ cover: String?, small: Bool) -> some View {
        MusicCoverFill(cover: cover)
            .clipShape(RoundedRectangle(cornerRadius: small ? 8 : 6, style: .continuous))
    }

    /// 播客这一集的 shownotes（没有就用节目简介）
    private func podcastNotes(_ t: MusicTrack) -> String? {
        guard PodcastStore.isPodcast(t), let s = podcasts.show(t.folderId) else { return nil }
        let pre = "pod:" + s.id.uuidString + ":"
        let e = s.episodes.first { pre + $0.id == t.id }
        let n = (e?.summary ?? s.summary)?.trimmingCharacters(in: .whitespacesAndNewlines)
        return n?.isEmpty == false ? n : nil
    }

    /// 播放页往下拖：交给 MusicExpand（同音乐播放页）
    private var collapseDrag: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .onChanged { v in if inOverlay { ex.dragChanged(v.translation) } }
            .onEnded { v in if inOverlay { ex.dragEnded(v) } }
    }

    /// 找这一章所在的书：先用曲库里这首现在的分组（读标签 / 合并季之后 key 会变），找不到就用播放队列拼一本，保证全书进度和剩余时间总能显示
    private func bookFor(_ t: MusicTrack?) -> MusicAlbum? {
        guard let t else { return nil }
        let key = MusicStore.track(t.id)?.albumKey ?? t.albumKey
        if let a = store.album(key) ?? store.album(t.albumKey) { return a }
        let q = player.queue
        guard !q.isEmpty else { return nil }
        return MusicAlbum(id: key, title: t.album, artist: t.albumArtistName, cover: t.cover, tracks: q, year: t.year)
    }

    /// 播放页中间的文字稿：生成中显示进度，生成好显示全文，点一句跳到那里
    @ViewBuilder private func inlinePanel(_ t: MusicTrack) -> some View {
        let mine = job.trackId == t.id
        let lines = mine && !job.lines.isEmpty ? job.lines : savedLines
        if mine && job.running && lines.isEmpty {
            VStack(spacing: 10) {
                Spacer(minLength: 0)
                Image(systemName: "waveform").font(.system(size: 26)).foregroundStyle(.white.opacity(0.7))
                Text("正在生成文字稿").font(.title3)
                Text(job.progressText).font(.footnote).monospacedDigit().foregroundStyle(.white.opacity(0.75))
                ProgressView(value: job.progress).tint(.white).frame(maxWidth: 200)
                Text("生成好就显示在这里。生成时请让 Hark 影音留在前台。").font(.caption).foregroundStyle(.white.opacity(0.6))
                    .multilineTextAlignment(.center)
                HStack(spacing: 12) {
                    Button("查看详情") { showTranscript = true }.font(.footnote.weight(.medium))
                        .padding(.horizontal, 14).padding(.vertical, 7).musicGlassCapsule()
                    Button("停止") { job.cancel() }.font(.footnote.weight(.medium))
                        .padding(.horizontal, 14).padding(.vertical, 7).musicGlassCapsule()
                }
                .padding(.top, 4)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
        } else if lines.isEmpty, let notes = podcastNotes(t) {
            // 1.23.267 播客：没有文字稿时显示这一集的 shownotes（有时间戳章节就列出来，点了跳过去）；原来的「生成文字稿」放在最后
            PodcastNotesView(text: notes, trackId: t.id,
                             status: mine && !job.status.isEmpty && !job.running ? job.status : nil,
                             otherRunning: job.running && !mine) { job.start(t) }
        } else if lines.isEmpty {
            VStack(spacing: 10) {
                Spacer(minLength: 0)
                Image(systemName: "text.quote").font(.system(size: 26)).foregroundStyle(.white.opacity(0.7))
                Text("这一章还没有文字稿").font(.title3)
                if mine, !job.status.isEmpty, !job.running { Text(job.status).font(.caption).foregroundStyle(.orange).multilineTextAlignment(.center) }
                Button { job.start(t) } label: { Label("生成文字稿", systemImage: "waveform.and.mic").font(.footnote.weight(.medium)) }
                    .padding(.horizontal, 14).padding(.vertical, 7).musicGlassCapsule()
                    .disabled(job.running)
                if job.running, !mine { Text("另一章正在生成，等它完成").font(.caption).foregroundStyle(.white.opacity(0.6)) }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
        } else {
            TranscriptFollowView(lines: lines, trackId: t.id,
                                 note: mine && job.running ? "还在识别 \(Int(job.progress * 100))%，后面的内容稍后出现" : nil)
        }
    }

    private func bottomItem(_ big: String, _ small: String) -> some View {
        HStack(spacing: 4) { Text(big).font(.subheadline.weight(.semibold)); Text(small).font(.footnote) }
            .padding(.horizontal, 9).padding(.vertical, 7).lineLimit(1)
    }
    private func bottomItem(_ img: Image, _ small: String) -> some View {
        HStack(spacing: 4) { img.font(.subheadline); Text(small).font(.footnote).lineLimit(1) }
            .padding(.horizontal, 9).padding(.vertical, 7)
    }

    private var sleepText: String {
        if player.sleepChapterEnd { return "本章完" }
        if let d = player.sleepAt { return "\(max(1, Int(d.timeIntervalSinceNow / 60) + 1)) 分" }
        return "定时"
    }

    @ViewBuilder private var rateMenu: some View {
        Picker("播放速度", selection: Binding(get: { player.bookRate }, set: { player.setBookRate($0) })) {
            ForEach([0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0] as [Float], id: \.self) { r in
                Text(String(format: "%g 倍", Double(r))).tag(r)
            }
        }
    }

    @ViewBuilder private func bookmarkMenu(_ t: MusicTrack?) -> some View {
        if let t {
            Button {
                prefs.addMark(t.id, player.elapsed)
                markNote = "已在 \(MusicTime.text(player.elapsed)) 加了书签"
            } label: { Label("在当前位置加书签", systemImage: "bookmark.fill") }
            let ms = prefs.marks[t.id] ?? []
            if !ms.isEmpty {
                Section("本章书签") {
                    ForEach(ms, id: \.self) { sec in
                        Button { player.seek(sec) } label: { Label(MusicTime.text(sec), systemImage: "bookmark") }
                    }
                }
                LockedMenu("删除书签") {
                    ForEach(ms, id: \.self) { sec in
                        Button(MusicTime.text(sec), role: .destructive) { prefs.removeMark(t.id, sec) }
                    }
                }
            }
        }
    }

    private func closeMore555() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            showMore555 = false; playerExpand555 = nil
        }
    }

    /// 关弹窗后再执行（前往这本书/信息/编辑不被弹窗动画盖住）
    private func runMore555(_ action: @escaping () -> Void) {
        closeMore555()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { action() }   // 623 等系统 sheet 收完再推页/弹呈现
    }

    private func togglePlayerExpand555(_ key: String) {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            playerExpand555 = playerExpand555 == key ? nil : key
        }
    }

    // MARK: 1.23.555 播放页三点底部弹窗（HTML 4_有声书播放页）
    // 快捷排睡眠定时/语速/添加书签/收藏；前往这本书/这本书信息；
    // 跳过片头片尾、标签与封面收二级展开。播放页布局背景不动。
    @ViewBuilder private func playerSheet555(_ t: MusicTrack?, book: MusicAlbum?,
                                             idx: Int, total: Int) -> some View {
        let remainMin = max(0, Int((player.duration - player.elapsed)
                                   / Double(max(player.bookRate, 0.1)) / 60))
        let bookFav555 = book.map { b in
            !b.tracks.isEmpty && b.tracks.allSatisfy { user.isFavorite($0.id) }
        } ?? false
        MusicSheetHead552(title: t?.title ?? book?.title ?? "有声书",
                          subtitle: "第 \(idx + 1) / \(total) 集 · 本集剩余 \(remainMin) 分钟") {
            MusicCover(cover: t?.cover ?? book?.cover, size: 50, corner: 10)
        }
        HStack(spacing: 8) {
            MusicSheetQuick552(title: sleepText == "定时" ? "睡眠定时" : "睡眠 \(sleepText)",
                               icon: "moon.zzz") {
                closeMore555()
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.3) {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        showSleep555 = true
                    }
                }
            }
            MusicSheetQuick552(title: "语速 \(String(format: "%g", Double(player.bookRate)))×",
                               icon: "gauge.with.dots.needle.50percent",
                               open: playerExpand555 == "rate") {
                togglePlayerExpand555("rate")
            }
            MusicSheetQuick552(title: "添加书签", icon: "bookmark", disabled: t == nil) {
                if let t {
                    runMore555 {
                        prefs.addMark(t.id, player.elapsed)
                        markNote = "已在 \(MusicTime.text(player.elapsed)) 加了书签"
                    }
                }
            }
            if let book {
                MusicSheetQuick552(title: bookFav555 ? "已收藏" : "收藏",
                                   icon: bookFav555 ? "heart.fill" : "heart") {
                    runMore555 {
                        for x in book.tracks where user.isFavorite(x.id) == bookFav555 {
                            user.toggleFavorite(x.id)
                        }
                    }
                }
            }
        }
        .padding(.bottom, 12)
        if playerExpand555 == "rate" {
            MusicSheetGroup552 {
                ForEach([0.75, 1.0, 1.25, 1.5, 1.75, 2.0, 2.5, 3.0] as [Float], id: \.self) { r in
                    MusicSheetSubRow552(title: String(format: "%g 倍", Double(r)),
                                        icon: player.bookRate == r ? "checkmark" : "gauge.with.dots.needle.50percent") {
                        player.setBookRate(r)
                        togglePlayerExpand555("rate")
                    }
                }
            }
        }
        if let book {
            let p = prefs.get(book.id)
            MusicSheetGroup552 {
                MusicSheetRow552(title: "前往这本书", icon: "book") {
                    runMore555 { goto = MusicGoto(route: .book(book.id)) }
                }
                MusicSheetSep552()
                MusicSheetRow552(title: "这本书信息", icon: "info.circle") {
                    runMore555 { showInfo = true }
                }
                MusicSheetSep552()
                MusicSheetRow552(title: "跳过片头片尾", icon: "forward.end",
                                 value: (p.intro == 0 && p.outro == 0)
                                     ? "关" : "头 \(Int(p.intro)) 秒 · 尾 \(Int(p.outro)) 秒",
                                 chevron: true, open: playerExpand555 == "skip") {
                    togglePlayerExpand555("skip")
                }
                if playerExpand555 == "skip" { playerSkipRows555(book, p) }
                MusicSheetSep552()
                MusicSheetRow552(title: "标签与封面", icon: "tag", chevron: true,
                                 open: playerExpand555 == "meta") {
                    togglePlayerExpand555("meta")
                }
                if playerExpand555 == "meta" {
                    MusicSheetSubRow552(title: "编辑标签", icon: "pencil") {
                        runMore555 { edit = book }
                    }
                    MusicSheetSubRow552(title: "重新读取标签", icon: "tag") {
                        runMore555 {
                            markNote = nil
                            Task { await store.readTags(book: book) }
                        }
                    }
                    MusicSheetSubRow552(title: "更换图片（相册）", icon: "photo") {
                        runMore555 { pickPhoto555 = true }
                    }
                }
            }
        }
    }

    @ViewBuilder private func playerSkipRows555(_ book: MusicAlbum, _ p: BookPrefs.Book) -> some View {
        let skips: [Double] = [0, 5, 10, 15, 20, 30, 45, 60, 90, 120]
        Text("跳过片头").font(.system(size: 13))
            .foregroundStyle(Color.white.opacity(0.55))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 54).padding(.top, 8)
        ForEach(skips, id: \.self) { v in
            MusicSheetSubRow552(title: v == 0 ? "不跳过" : "\(Int(v)) 秒",
                                icon: p.intro == v ? "checkmark" : "forward.end") {
                prefs.update(book.id) { $0.intro = v }
            }
        }
        Text("跳过片尾").font(.system(size: 13))
            .foregroundStyle(Color.white.opacity(0.55))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 54).padding(.top, 8)
        ForEach(skips, id: \.self) { v in
            MusicSheetSubRow552(title: v == 0 ? "不跳过" : "\(Int(v)) 秒",
                                icon: p.outro == v ? "checkmark" : "backward.end") {
                prefs.update(book.id) { $0.outro = v }
            }
        }
    }
}

// MARK: - 文字稿（iPhone 本机语音识别）

@MainActor
final class TranscriptJob: ObservableObject {
    static let shared = TranscriptJob()
    struct Line: Codable, Hashable { var at: Double; var text: String }
    @Published private(set) var trackId: String?
    @Published private(set) var progress: Double = 0
    @Published private(set) var status = ""
    @Published private(set) var lines: [Line] = []
    @Published private(set) var running = false
    private var task: Task<Void, Never>?
    /// 长章节（十几个小时）1% 要好几分钟，显示一位小数和已识别句数
    var progressText: String {
        String(format: "正在识别 %.1f%%", progress * 100) + (lines.isEmpty ? "" : "，已识别 \(lines.count) 句")
    }

    /// 1.23.188：文字稿跟有声书走（Audiobooks/transcripts），旧的 Music/transcripts 第一次用到时整个挪过来
    private nonisolated static let dir: URL = {
        let fm = FileManager.default
        let d = AudiobookStore.dir.appendingPathComponent("transcripts", isDirectory: true)
        let old = ChannelDirs.music.appendingPathComponent("transcripts", isDirectory: true)
        if !fm.fileExists(atPath: d.path), fm.fileExists(atPath: old.path) { try? fm.moveItem(at: old, to: d) }
        try? fm.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    nonisolated static func file(_ id: String) -> URL {
        dir.appendingPathComponent(Hash.md5(id) + ".json")
    }
    static func saved(_ id: String) -> [Line]? {
        guard let d = try? Data(contentsOf: file(id)) else { return nil }
        return try? JSONDecoder().decode([Line].self, from: d)
    }

    /// 文件名里不能用的字符换掉
    nonisolated static func safeName(_ s: String, _ fallback: String) -> String {
        let bad = CharacterSet(charactersIn: "/\\:*?\"<>|").union(.newlines).union(.controlCharacters)
        let v = s.components(separatedBy: bad).joined(separator: " ").trimmingCharacters(in: .whitespaces)
        let t = v.hasPrefix(".") ? String(v.drop(while: { $0 == "." })) : v
        return t.isEmpty ? fallback : String(t.prefix(120))
    }

    /// LRC 版写到 Documents/文字稿/<书名>/<章节名>.lrc，文件 App 里能看到
    static func exportText(_ t: MusicTrack, _ lines: [Line]) {
        let docs = FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
        let dir = docs.appendingPathComponent("文字稿").appendingPathComponent(safeName(t.album, "未知书名"))
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        var name = safeName(t.title, t.file.baseName)
        if let n = t.track, n > 0, !name.hasPrefix(String(n)) { name = String(format: "%03d ", n) + name }
        if let d = t.disc, d > 1 { name = "第\(d)季 " + name }
        // LRC：[mm:ss.xx]一句，每段 50 秒；分钟超过 99 也照写
        func stamp(_ x: Double) -> String {
            let cs = Int((max(0, x) * 100).rounded())
            return String(format: "[%02d:%02d.%02d]", cs / 6000, (cs / 100) % 60, cs % 100)
        }
        var head = ["[ti:\(t.title)]", "[al:\(t.album)]"]
        if !t.artist.isEmpty { head.append("[ar:\(t.artist)]") }
        head.append("[by:Hark 影音 语音识别]")
        let body = lines.map { stamp($0.at) + $0.text.replacingOccurrences(of: "\n", with: " ") }
        try? ((head + body).joined(separator: "\n") + "\n").write(to: dir.appendingPathComponent(name + ".lrc"), atomically: true, encoding: .utf8)
    }

    func cancel() { task?.cancel(); task = nil; running = false; status = "已停止" }

    func start(_ t: MusicTrack) {
        guard task == nil else { return }
        trackId = t.id
        lines = []
        progress = 0
        status = "准备中"
        running = true
        task = Task { [weak self] in
            await self?.run(t)
            self?.task = nil
            self?.running = false
        }
    }

    private func run(_ t: MusicTrack) async {
        let auth = await withCheckedContinuation { (c: CheckedContinuation<SFSpeechRecognizerAuthorizationStatus, Never>) in
            SFSpeechRecognizer.requestAuthorization { c.resume(returning: $0) }
        }
        guard auth == .authorized else { status = "没有语音识别权限，请到 设置 › Hark 影音 打开「语音识别」"; return }
        let lang = Self.guessLocale(t)
        guard let rec = SFSpeechRecognizer(locale: Locale(identifier: lang)) else { status = "这台 iPhone 不支持 \(lang) 语音识别"; return }
        // 先缓存到本机
        let off = MusicOffline.shared
        if off.localURL(t) == nil {
            status = "正在把这一章缓存到本机…"
            off.download([t])
            while off.localURL(t) == nil {
                if Task.isCancelled { return }
                if !off.downloading.contains(t.id) { status = off.lastError ?? "缓存失败"; return }
                try? await Task.sleep(nanoseconds: 500_000_000)
            }
        }
        guard let url = off.localURL(t) else { status = "缓存失败"; return }
        let asset = AVURLAsset(url: url)
        guard let track = try? await asset.loadTracks(withMediaType: .audio).first else {
            status = "这个格式 iPhone 系统读不了（\(t.file.ext.uppercased())），没法生成文字稿"; return
        }
        let fileDur = (try? await asset.load(.duration))?.seconds ?? 0
        let start = t.cueStart ?? 0
        let end = t.cueEnd ?? (fileDur.isFinite && fileDur > 0 ? fileDur : (t.duration ?? 0) + start)
        guard end > start else { status = "读不到时长"; return }
        let onDevice = rec.supportsOnDeviceRecognition
        status = onDevice ? "本机识别中（不上传）" : "识别中（这台机器不支持离线识别，会用 Apple 的服务器）"
        // 1.23.28：每 30 秒一段顺序识别，按识别结果里每个词的时间拆成一句一句（以前 50 秒一整段，而且识别卡住会停在那里）
        var at = start
        var out: [Line] = []
        var failed = 0
        // 1.23.119：每 15 秒一段、前后多读 1.5 秒重叠，重叠中点为界分给前后两段，边界上的字不再被切掉；
        // 段短也避开本机识别遇到停顿只留最后一句的问题。整章的词先拼起来再统一断句，不会在段落边界断句。
        let step = 15.0, lap = 1.5
        var words: [Seg] = []
        var emitted = 0
        while at < end {
            if Task.isCancelled { return }
            let len = min(step, end - at)
            let from = max(start, at - lap / 2)
            let readLen = min(end, at + len + lap / 2) - from
            var segs = await Self.recognize(asset: asset, track: track, from: from, length: readLen, rec: rec, onDevice: onDevice)
            if segs == nil, !Task.isCancelled {
                // 失败重试一次；本机不行就换服务器再试
                try? await Task.sleep(nanoseconds: 800_000_000)
                segs = await Self.recognize(asset: asset, track: track, from: from, length: readLen, rec: rec, onDevice: onDevice)
                if segs == nil, onDevice, !Task.isCancelled {
                    segs = await Self.recognize(asset: asset, track: track, from: from, length: readLen, rec: rec, onDevice: false)
                }
            }
            if let segs {
                let lo = at - start, hi = at + len - start
                for w in segs {
                    let a = w.at + (from - start)
                    if a >= lo - (at == start ? 1 : 0), a < hi || at + len >= end { words.append(Seg(at: a, dur: w.dur, text: w.text)) }
                }
                // 已经确定的句子先显示（最后一句可能还没说完，留到下一段）
                let ss = Self.sentences(words, offset: 0)
                if ss.count > 1 { out = Array(ss.dropLast()); if out.count != emitted { emitted = out.count; lines = out } }
            } else {
                failed += 1
            }
            at += len
            progress = (at - start) / (end - start)
            status = (onDevice ? "本机识别中" : "识别中") + "（\(Int(progress * 100))%，已识别 \(out.count) 句）"
        }
        // 1.23.120：补漏。整章按时间检查，两个词之间空了 3 秒以上（含失败的段）就把这段单独再识别一次，
        // 本机识别不出来再用服务器；真没说话就是空，不影响。保证每一秒都识别过至少两次。
        words.sort { $0.at < $1.at }
        var gaps: [(Double, Double)] = []
        var prev = 0.0
        for w in words { if w.at - prev >= 3 { gaps.append((prev, w.at)) }; prev = max(prev, w.at + w.dur) }
        if (end - start) - prev >= 3 { gaps.append((prev, end - start)) }
        for (gi, g) in gaps.enumerated() {
            if Task.isCancelled { return }
            status = "补漏中（\(gi + 1)/\(gaps.count)）"
            var a = g.0
            while a < g.1 {
                if Task.isCancelled { return }
                let len = min(10, g.1 - a)
                let from = start + max(0, a - 0.5)
                let readLen = min(end, start + a + len + 0.5) - from
                var segs = await Self.recognize(asset: asset, track: track, from: from, length: readLen, rec: rec, onDevice: onDevice)
                if (segs == nil || segs?.isEmpty == true), onDevice {
                    segs = await Self.recognize(asset: asset, track: track, from: from, length: readLen, rec: rec, onDevice: false)
                }
                for w in segs ?? [] {
                    let t = w.at + (from - start)
                    if t >= a - 0.2, t < a + len { words.append(Seg(at: t, dur: w.dur, text: w.text)) }
                }
                a += len
            }
        }
        words.sort { $0.at < $1.at }
        out = Self.sentences(words, offset: 0)
        lines = out
        if let d = try? JSONEncoder().encode(out) { try? d.write(to: Self.file(t.id), options: .atomic) }
        if !out.isEmpty { Self.exportText(t, out) }
        status = out.isEmpty ? "没识别出文字" : "完成，共 \(out.count) 句" + (failed > 0 ? "（有 \(failed) 段没识别出来）" : "") + "，已存到 文件 App › Hark 影音 › 文字稿 › \(Self.safeName(t.album, "未知书名"))"
    }

    struct Seg { var at: Double; var dur: Double; var text: String }

    /// 词 → 句：遇到句号问号感叹号断句；逗号处句子够长也断；两个词之间停顿超过 0.7 秒也断；一句最长 40 字
    nonisolated static func sentences(_ segs: [Seg], offset: Double) -> [Line] {
        var out: [Line] = []
        var buf = ""
        var startAt: Double?
        var lastEnd: Double = 0
        let hard: Set<Character> = ["。", "！", "？", "!", "?", "…", "；", ";", "."]
        let soft: Set<Character> = ["，", ",", "、", "：", ":"]
        func flush() {
            let t = buf.trimmingCharacters(in: .whitespaces)
            if !t.isEmpty, let a = startAt { out.append(Line(at: max(0, offset + a), text: t)) }
            buf = ""; startAt = nil
        }
        for s in segs {
            let w = s.text
            guard !w.isEmpty else { continue }
            if startAt != nil, s.at - lastEnd > 0.7, buf.count >= 4 { flush() }
            if startAt == nil { startAt = s.at }
            let latin = w.unicodeScalars.first.map { $0.isASCII } ?? false
            if latin, let l = buf.last, l.isLetter || l.isNumber { buf += " " }
            buf += w
            lastEnd = s.at + s.dur
            if let c = w.last {
                if hard.contains(c) || (soft.contains(c) && buf.count >= 16) || buf.count >= 40 { flush() }
            }
        }
        flush()
        return out
    }

    /// 识别一段：返回带时间的词（失败或超时返回 nil，没有说话返回空数组）
    private static func recognize(asset: AVURLAsset, track: AVAssetTrack, from: Double, length: Double,
                                  rec: SFSpeechRecognizer, onDevice: Bool) async -> [Seg]? {
        guard let reader = try? AVAssetReader(asset: asset) else { return nil }
        reader.timeRange = CMTimeRange(start: CMTime(seconds: from, preferredTimescale: 600), duration: CMTime(seconds: length, preferredTimescale: 600))
        let out = AVAssetReaderTrackOutput(track: track, outputSettings: [
            AVFormatIDKey: kAudioFormatLinearPCM, AVSampleRateKey: 16000, AVNumberOfChannelsKey: 1,
            AVLinearPCMBitDepthKey: 16, AVLinearPCMIsFloatKey: false, AVLinearPCMIsBigEndianKey: false, AVLinearPCMIsNonInterleaved: false,
        ])
        guard reader.canAdd(out) else { return nil }
        reader.add(out)
        guard reader.startReading() else { return nil }
        let req = SFSpeechAudioBufferRecognitionRequest()
        req.shouldReportPartialResults = false
        req.requiresOnDeviceRecognition = onDevice
        req.addsPunctuation = true
        req.taskHint = .dictation
        while let sb = out.copyNextSampleBuffer() { req.appendAudioSampleBuffer(sb) }
        req.endAudio()
        final class Once: @unchecked Sendable {
            private let lock = NSLock()
            private var done = false
            func claim() -> Bool { lock.lock(); defer { lock.unlock() }; if done { return false }; done = true; return true }
        }
        let once = Once()
        return await withCheckedContinuation { (c: CheckedContinuation<[Seg]?, Never>) in
            let task = rec.recognitionTask(with: req) { r, e in
                if let r, r.isFinal {
                    guard once.claim() else { return }
                    let segs = r.bestTranscription.segments.map { Seg(at: $0.timestamp, dur: $0.duration, text: $0.substring) }
                    c.resume(returning: segs)
                } else if let e {
                    guard once.claim() else { return }
                    // 「没检测到说话」不算失败
                    let ns = e as NSError
                    c.resume(returning: ns.code == 1110 || ns.code == 203 ? [] : nil)
                }
            }
            // 超时：识别没回应就放弃这一段，不再卡住整章
            DispatchQueue.global().asyncAfter(deadline: .now() + 90) {
                guard once.claim() else { return }
                task.cancel()
                c.resume(returning: nil)
            }
        }
    }

    /// 简单判断：书名 / 章节名里有中文就用普通话，否则用系统语言
    private static func guessLocale(_ t: MusicTrack) -> String {
        let s = t.title + t.album
        if s.unicodeScalars.contains(where: { (0x4E00...0x9FFF).contains($0.value) }) { return "zh-CN" }
        return Locale.current.identifier
    }
}

struct TranscriptSheet: View {
    var track: MusicTrack
    @ObservedObject private var job = TranscriptJob.shared
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var user = MusicUserData.shared
    @Environment(\.dismiss) private var dismiss
    @State private var saved: [TranscriptJob.Line]?

    var body: some View {
        let mine = job.trackId == track.id
        let lines = mine && !job.lines.isEmpty ? job.lines : (saved ?? [])
        NavigationStack {
            List { Group {
                if mine && job.running {
                    Section {
                        VStack(alignment: .leading, spacing: 6) {
                            Text(job.status).font(.footnote)
                            ProgressView(value: job.progress)
                        }
                        Button("停止", role: .destructive) { job.cancel() }
                    }
                } else if lines.isEmpty {
                    Section {
                        Text("用 iPhone 自带的语音识别把这一章转成文字。会先把这一章缓存到本机，支持离线识别的机型不会上传。一小时的章节大约要几分钟。")
                            .font(.footnote).foregroundStyle(.secondary)
                        if mine, !job.status.isEmpty { Text(job.status).font(.footnote).foregroundStyle(.orange) }
                        Button { job.start(track) } label: { Label("生成文字稿", systemImage: "waveform.and.mic") }
                            .disabled(job.running)
                        if job.running, !mine { Text("另一章正在生成，等它完成").font(.footnote).foregroundStyle(.secondary) }
                    }
                }
                if !lines.isEmpty, !job.running {
                    Section {
                        Button { job.start(track) } label: { Label("重新生成（更完整，每句都有）", systemImage: "arrow.clockwise") }
                    }
                }
                ForEach(Array(lines.enumerated()), id: \.offset) { i, l in
                    let nextAt = i + 1 < lines.count ? lines[i + 1].at : Double.infinity
                    Button { if player.current?.id == track.id { player.seek(l.at) } } label: {
                        MusicClockView { e in
                            let now = player.current?.id == track.id && e + 0.15 >= l.at && e + 0.15 < nextAt
                            VStack(alignment: .leading, spacing: 4) {
                                Text(MusicTime.text(max(l.at, 0.1))).font(.caption).monospacedDigit().foregroundStyle(.secondary)
                                Text(l.text).foregroundStyle(now ? AudiobookTheme.pink : .primary)
                            }
                        }
                    }
                    .buttonStyle(.plain)
                }
            }.glassRows() }.glassPage(music: true)
            .navigationTitle("文字稿")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("关闭") { dismiss() } }
                if !lines.isEmpty, !(mine && job.running) {
                    ToolbarItem(placement: .confirmationAction) {
                        LockedMenu {
                            ShareLink(item: lines.map { "[\(MusicTime.text(max($0.at, 0.1)))] \($0.text)" }.joined(separator: "\n")) {
                                Label("分享文字稿", systemImage: "square.and.arrow.up")
                            }
                            Button { UIPasteboard.general.string = lines.map(\.text).joined(separator: "\n") } label: { Label("复制全文", systemImage: "doc.on.doc") }
                            Button { saved = nil; job.start(track) } label: { Label("重新生成", systemImage: "arrow.clockwise") }
                        } label: { Image(systemName: "ellipsis.circle") }.accessibilityLabel("更多")
                    }
                }
            }
            .task { saved = TranscriptJob.saved(track.id) }
        }
    }
}


// MARK: - 1.23.24 音乐 ⇄ 有声书 标记、单集编辑标签

/// 旧的 books.json 没有 asBook 等字段：缺了就用默认值，不能整份读失败
extension BookPrefs.Book {
    private enum K: String, CodingKey { case intro, outro, pinned, archived, hidden, asMusic, asBook }
    init(from decoder: Decoder) throws {
        self.init()
        let c = try decoder.container(keyedBy: K.self)
        intro = try c.decodeIfPresent(Double.self, forKey: .intro) ?? 0
        outro = try c.decodeIfPresent(Double.self, forKey: .outro) ?? 0
        pinned = try c.decodeIfPresent(Bool.self, forKey: .pinned) ?? false
        archived = try c.decodeIfPresent(Bool.self, forKey: .archived) ?? false
        hidden = try c.decodeIfPresent(Bool.self, forKey: .hidden) ?? false
        asMusic = try c.decodeIfPresent(Bool.self, forKey: .asMusic) ?? false
        asBook = try c.decodeIfPresent(Bool.self, forKey: .asBook) ?? false
    }
}

/// 整张专辑 / 整本书换到另一边：在音乐里显示「标记为有声书」，在有声书里显示「标记为音乐」
struct KindMarkButton: View {
    var track: MusicTrack
    @ObservedObject private var prefs = BookPrefs.shared

    var body: some View {
        let store = MusicStore.shared
        let key = track.albumKey
        let folderMusic = store.folderKind(of: track) == .music
        if store.kind(of: track) == .music {
            Button {
                prefs.update(key) { $0.asMusic = false; $0.asBook = folderMusic }
            } label: { Label("移到有声书", systemImage: "book") } // 1.23.550 文案缩短一行
        } else {
            Button {
                prefs.update(key) { $0.asBook = false; $0.asMusic = !folderMusic }
            } label: { Label("移到音乐", systemImage: "music.note") }
        }
    }
}

/// 有声书单集「编辑标签」：标题 / 演播，只改 App 里的信息
struct TrackEditSheet: View {
    var track: MusicTrack
    @Environment(\.dismiss) private var dismiss
    @State private var title = ""
    @State private var narrator = ""

    var body: some View {
        NavigationStack {
            Form { Group {
                Section {
                    TextField("标题", text: $title)
                    TextField("演播", text: $narrator)
                } header: { Text(track.file.name) } footer: { Text("只改 App 里的信息，不改网盘上的文件。改过之后重新扫描、读标签都不会覆盖。") }
            }.glassRows() }.glassPage(music: true)
            .navigationTitle("编辑标签")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") {
                        MusicStore.shared.editTrack(track.id, title: title.trimmed.isEmpty ? track.title : title.trimmed,
                                                    narrator: narrator.trimmed)
                        dismiss()
                    }
                }
            }
            .onAppear {
                title = track.title
                narrator = track.artist == "未知歌手" ? "" : track.artist
            }
        }
    }
}


// MARK: - 1.23.28 文字稿逐句跟随（像歌词：说到哪句亮哪句）
/// 只有这个视图观察播放进度，外面带菜单的页面不跟着重绘
struct TranscriptFollowView: View {
    var lines: [TranscriptJob.Line]
    var trackId: String
    var note: String? = nil
    var light = true
    @ObservedObject private var clock = MusicClock.shared
    @State private var touchedAt: Date = .distantPast

    private func currentIndex(_ at: Double) -> Int? {
        guard at >= 0, !lines.isEmpty else { return nil }
        var lo = 0, hi = lines.count - 1, ans: Int? = nil
        while lo <= hi {
            let m = (lo + hi) / 2
            if lines[m].at <= at + 0.15 { ans = m; lo = m + 1 } else { hi = m - 1 }
        }
        return ans
    }

    var body: some View {
        let playing = MusicPlayer.shared.current?.id == trackId
        let cur = playing ? currentIndex(clock.elapsed) : nil
        let base: Color = light ? .white : .primary
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: .leading, spacing: 14) {
                    if let note { Text(note).font(.caption).foregroundStyle(base.opacity(0.6)) }
                    ForEach(Array(lines.enumerated()), id: \.offset) { i, l in
                        let on = i == cur
                        Button { if playing { MusicPlayer.shared.seek(l.at) } } label: {
                            Text(l.text)
                                .font(.system(size: on ? 23 : 20, weight: on ? .bold : .semibold))
                                .foregroundStyle(on ? base : base.opacity(cur == nil ? 0.75 : 0.35))
                                .multilineTextAlignment(.leading)
                                .frame(maxWidth: .infinity, alignment: .leading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(i)
                        .animation(.easeOut(duration: 0.25), value: on)
                    }
                }
                .padding(.vertical, 40)
            }
            .scrollIndicators(.hidden)
            .simultaneousGesture(DragGesture(minimumDistance: 8).onChanged { _ in touchedAt = Date() })
            .onChange(of: cur) { _, c in
                // 手动滑动后 3 秒内不自动跟随
                guard let c, Date().timeIntervalSince(touchedAt) > 3 else { return }
                withAnimation(.easeInOut(duration: 0.35)) { proxy.scrollTo(c, anchor: .center) }
            }
            .onAppear { if let c = cur { proxy.scrollTo(c, anchor: .center) } }
        }
    }
}

// MARK: - 1.23.267 有声书 / 播客播放页：封面 ⇄ 文稿态

/// 1.23.542 有声书播放页进度条：自绘小药丸滑块 24x14（系统 Slider iOS 26 滑块巨大遮轨道），
/// 轨道高 6、已播白/未播半透明白；拖动只报比例预览，松手由调用方 seek
struct BookProgressBar542: View {
    var frac: Double
    var scrubbing: Bool
    var onScrub: (Double) -> Void
    var onEnded: () -> Void
    var body: some View {
        GeometryReader { g in
            let w = max(g.size.width, 1)
            let x = w * CGFloat(min(1, max(0, frac)))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.25)).frame(height: 6)
                Capsule().fill(Color.white).frame(width: x, height: 6)
                Capsule().fill(Color.white)
                    .frame(width: 24, height: 14)
                    .shadow(color: Color.black.opacity(0.35), radius: 4, y: 1)
                    .offset(x: min(max(0, x - 12), max(0, w - 24)))
            }
            .frame(width: w, height: 30, alignment: .leading)
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 0)
                .onChanged { v in onScrub(Double(min(1, max(0, v.location.x / w)))) }
                .onEnded { _ in onEnded() })
            .animation(scrubbing ? nil : .linear(duration: 0.3), value: frac)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("播放进度")
            .accessibilityValue(Text("\(Int((min(1, max(0, frac)) * 100).rounded()))%"))
        }
        .frame(height: 30)
    }
}

/// 大封面和文稿态左上小封面登记成同一个 matchedGeometry 元素（切换时位置 / 大小连续过渡）；减弱动态效果时不登记，只淡入淡出
struct BookCoverMorph: ViewModifier {
    let id: String
    let ns: Namespace.ID
    var on: Bool
    @ViewBuilder func body(content: Content) -> some View {
        if on { content.matchedGeometryEffect(id: id, in: ns) } else { content }
    }
}

/// 播客文稿态：这一集的 shownotes。里面有「12:34 标题」这种时间戳行（至少两行、时间递增）就当章节列在上面：
/// 说到哪一章亮哪一章，点一章跳过去；下面是全文。原来空文稿页的「生成文字稿」放在最后（同一个功能，没加新按钮）
struct PodcastNotesView: View {
    var text: String
    var trackId: String
    var status: String? = nil
    var otherRunning = false
    var generate: () -> Void
    @ObservedObject private var clock = MusicClock.shared
    @ObservedObject private var job = TranscriptJob.shared

    /// 时间戳章节：行首（可带括号）h:mm:ss 或 mm:ss，后面是标题
    static func chapters(_ s: String) -> [TranscriptJob.Line] {
        guard let re = try? NSRegularExpression(pattern: #"^\s*[\[\(（【]?((?:\d{1,2}:)?\d{1,2}:\d{2})[\]\)）】]?\s*[-–—:：|·]?\s*(.+)$"#) else { return [] }
        var out: [TranscriptJob.Line] = []
        for raw in s.components(separatedBy: .newlines) {
            let line = raw as NSString
            guard let m = re.firstMatch(in: raw, range: NSRange(location: 0, length: line.length)), m.numberOfRanges >= 3 else { continue }
            let stamp = line.substring(with: m.range(at: 1))
            let title = line.substring(with: m.range(at: 2)).trimmingCharacters(in: .whitespaces)
            let sec = stamp.split(separator: ":").compactMap { Double($0) }.reduce(0) { $0 * 60 + $1 }
            guard !title.isEmpty else { continue }
            if let last = out.last, sec <= last.at { continue }
            out.append(TranscriptJob.Line(at: sec, text: title))
        }
        return out.count >= 2 ? out : []
    }

    var body: some View {
        let chs = Self.chapters(text)
        let playing = MusicPlayer.shared.current?.id == trackId
        let cur: Int? = playing ? chs.lastIndex(where: { $0.at <= clock.elapsed + 0.15 }) : nil
        ScrollView {
            VStack(alignment: .leading, spacing: 14) {
                if !chs.isEmpty {
                    Text("章节").font(.footnote).tracking(1).foregroundStyle(.white.opacity(0.6))
                    ForEach(Array(chs.enumerated()), id: \.offset) { i, c in
                        let on = i == cur
                        Button { if playing { MusicPlayer.shared.seek(c.at) } } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(MusicTime.text(c.at)).font(.subheadline).monospacedDigit()
                                    .foregroundStyle(.white.opacity(on ? 0.9 : 0.5))
                                    .frame(minWidth: 52, alignment: .leading)
                                Text(c.text).font(.system(size: on ? 19 : 17, weight: on ? .bold : .semibold))
                                    .foregroundStyle(on ? Color.white : Color.white.opacity(cur == nil ? 0.8 : 0.45))
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .animation(.easeOut(duration: 0.25), value: on)
                    }
                    Rectangle().fill(Color.white.opacity(0.2)).frame(height: 1).padding(.vertical, 6)
                }
                Text("节目简介").font(.footnote).tracking(1).foregroundStyle(.white.opacity(0.6))
                Text(text).font(.body).foregroundStyle(.white.opacity(0.85))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                VStack(spacing: 8) {
                    if let status { Text(status).font(.caption).foregroundStyle(.orange).multilineTextAlignment(.center) }
                    Button(action: generate) { Label("生成文字稿", systemImage: "waveform.and.mic").font(.footnote.weight(.medium)) }
                        .padding(.horizontal, 14).padding(.vertical, 7).musicGlassCapsule()
                        .disabled(job.running)
                    if otherRunning { Text("另一章正在生成，等它完成").font(.caption).foregroundStyle(.white.opacity(0.6)) }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 10)
            }
            .padding(.vertical, 12)
        }
        .scrollIndicators(.hidden)
    }
}

// MARK: - 1.23.560 有声书搜索页（用户代码包 8/9，深紫色调同 555）
// 下方菜单搜索（有声书通道时）只显示有声书内容：搜书名 / 作者 / 章节（支持拼音），
// 不显示音乐 / 电台 / 播客等其他分类。空搜：最近搜索（真历史）/ 快速筛选
// （在听 / 未开始 / 已听完 / 收藏 + 共 N 本）/ 推荐看看（真实书、换一批轮换）；
// 有词：全部 / 书名 / 作者 / 章节胶囊 + 书名 / 作者 / 章节分组组卡，命中词浅紫高亮，
// 点书进详情、点行尾播放钮续播、点章节播放 / 暂停。518 右滑返回保留（根搜索标签跟随）。

struct AudiobookSearchView: View {
    @Environment(\.searchActive593) private var searchActive593
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var user = MusicUserData.shared
    @ObservedObject private var prefs = BookPrefs.shared
    @State private var q = ""
    @State private var tab560: Tab560 = .all
    @State private var quick560: AudiobookFilter?
    @State private var history560: [String] = []
    @State private var recOffset560 = 0
    @State private var width560: CGFloat = 393
    @FocusState private var focused: Bool
    /// 书名 / 作者拼音键缓存（名字 -> 全拼 / 首字母），书增删改名后重算
    @State private var pinyin: [String: String] = [:]

    private enum Tab560: String, CaseIterable {
        case all = "全部", title = "书名", author = "作者", chapter = "章节"
    }

    private static let historyKey560 = "audiobook.search.history560"
    /// 浅紫高亮 / 选中胶囊（HTML #c9a7f5）
    private static let lilac560 = Color(red: 201 / 255, green: 167 / 255, blue: 245 / 255)

    private var trimmed: String { q.trimmingCharacters(in: .whitespaces) }
    private var books: [MusicAlbum] { store.books(.audiobook) }

    private func pinyinHit560(_ name: String, _ qq: String) -> Bool {
        guard let k = pinyin[name], !k.isEmpty else { return false }
        return PinyinKey.match(k, qq)
    }

    private func titleHit560(_ b: MusicAlbum) -> Bool {
        let t: String = trimmed
        if b.title.localizedCaseInsensitiveContains(t) { return true }
        let qq: String = t.lowercased().filter { $0 != " " }
        return !qq.isEmpty && qq.allSatisfy { $0.isASCII } && pinyinHit560(b.title, qq)
    }

    private func authorHit560(_ b: MusicAlbum) -> Bool {
        let t: String = trimmed
        if b.artist.localizedCaseInsensitiveContains(t) { return true }
        let qq: String = t.lowercased().filter { $0 != " " }
        return !qq.isEmpty && qq.allSatisfy { $0.isASCII } && pinyinHit560(b.artist, qq)
    }

    private var titleHits560: [MusicAlbum] { books.filter(titleHit560) }
    /// 作者组不与书名组重复同一本书
    private var authorHits560: [MusicAlbum] {
        let seen: Set<String> = Set(titleHits560.map(\.id))
        return books.filter { !seen.contains($0.id) && authorHit560($0) }
    }

    private struct ChapterHit: Identifiable {
        let book: MusicAlbum
        let index: Int
        var track: MusicTrack { book.tracks[index] }
        var id: String { track.id }
    }

    private var chapterHits: [ChapterHit] {
        let t: String = trimmed
        if t.isEmpty { return [] }
        var out: [ChapterHit] = []
        for b in books {
            for (i, tr) in b.tracks.enumerated() where tr.title.localizedCaseInsensitiveContains(t) {
                out.append(ChapterHit(book: b, index: i))
                if out.count >= 60 { return out }
            }
        }
        return out
    }

    private func status560(_ b: MusicAlbum) -> AudiobookFilter {
        let resume = MusicResume.shared
        if b.tracks.isEmpty { return .notStarted }
        if b.tracks.allSatisfy({ resume.finished($0.id) }) { return .finished }
        if b.tracks.contains(where: { resume.items[$0.id] != nil }) { return .listening }
        return .notStarted
    }

    private func quickBooks560(_ f: AudiobookFilter) -> [MusicAlbum] {
        if f == .favorite {
            return books.filter { !$0.tracks.isEmpty && $0.tracks.allSatisfy { user.isFavorite($0.id) } }
        }
        return books.filter { status560($0) == f }
    }

    /// 推荐池：没听完的书，最近听的在前，其次最近添加；换一批轮换取 4 本
    private var recommend560: [MusicAlbum] {
        let resume = MusicResume.shared
        let pool: [MusicAlbum] = books.filter { status560($0) != .finished && !$0.tracks.isEmpty }
            .sorted {
                let a: Date = resume.lastPlayed($0.tracks.map(\.id)) ?? $0.tracks.compactMap(\.added).max() ?? .distantPast
                let b: Date = resume.lastPlayed($1.tracks.map(\.id)) ?? $1.tracks.compactMap(\.added).max() ?? .distantPast
                return a > b
            }
        guard pool.count > 4 else { return pool }
        let start: Int = recOffset560 % pool.count
        return (0..<4).map { pool[(start + $0) % pool.count] }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 20) {
                    Text("搜索").font(.system(size: 34, weight: .bold))
                    field560
                    content560
                }
                .frame(maxWidth: 640, alignment: .leading)
                .frame(maxWidth: .infinity)
                .padding(.horizontal, 16)
                .padding(.top, 8)
                .padding(.bottom, 120)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
            .background { backdrop560 }
            .environment(\.colorScheme, .dark)
            .foregroundStyle(Color.white)
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: MusicRoute.self) { MusicRouteView(route: $0) }
            .searchSwipeBackRoot518()
        }
        .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
            if abs(w - width560) > 0.5 { width560 = w }
        }
        .onAppear {
            history560 = UserDefaults.standard.stringArray(forKey: Self.historyKey560) ?? []
        }
        .onChange(of: searchActive593) { _, on in   // 593 保活页重新激活刷新历史
            if on { history560 = UserDefaults.standard.stringArray(forKey: Self.historyKey560) ?? [] }
        }
        .task(id: books.map { $0.title + "|" + $0.artist }.joined(separator: "\n")) {
            var names: [String] = []
            for b in books { names.append(b.title); names.append(b.artist) }
            let uniq: [String] = Array(Set(names.filter { !$0.isEmpty }))
            let built: [String: String] = await Task.detached(priority: .utility) {
                var out: [String: String] = [:]
                for n in uniq { out[n] = PinyinKey.key(n) }
                return out
            }.value
            if !Task.isCancelled { pinyin = built }
        }
    }

    /// 深紫底（555 同族：顶 #2a2138 → 底 #16121c + 顶部紫辉光），玻璃在内容后
    private var backdrop560: some View {
        ZStack {
            LinearGradient(colors: [Color(red: 42 / 255, green: 33 / 255, blue: 56 / 255),
                                    Color(red: 30 / 255, green: 24 / 255, blue: 42 / 255),
                                    Color(red: 22 / 255, green: 18 / 255, blue: 28 / 255)] as [Color],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [Self.lilac560.opacity(0.16), Color.clear] as [Color],
                           center: UnitPoint(x: 0.5, y: 0.08), startRadius: 10, endRadius: 340)
        }
        .ignoresSafeArea()
    }

    private func record560(_ term: String) {
        let t: String = term.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return }
        history560.removeAll { $0 == t }
        history560.insert(t, at: 0)
        history560 = Array(history560.prefix(8))
        UserDefaults.standard.set(history560, forKey: Self.historyKey560)
    }

    // MARK: 搜索栏

    private var field560: some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass")
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.white.opacity(0.75))
            TextField("书名、作者、章节", text: $q)
                .focused($focused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .font(.system(size: 16))
                .tint(Self.lilac560)
                .onSubmit { record560(trimmed) }
                .onChange(of: q) { _, _ in
                    if trimmed.isEmpty { tab560 = .all }
                }
            if !q.isEmpty {
                Button { q = "" } label: {
                    Image(systemName: "xmark.circle.fill")
                        .foregroundStyle(Color.white.opacity(0.55))
                        .frame(width: 30, height: 30)
                }
                .buttonStyle(.plain)
                .accessibilityLabel("清除搜索")
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 44)
        .musicGlass(22, tint: AudiobookSheet555.tint.opacity(0.45))
    }

    // MARK: 内容

    @ViewBuilder private var content560: some View {
        if books.isEmpty {
            empty560("书架是空的", "先在文件源里添加有声书，再回来搜索")
        } else if trimmed.isEmpty {
            home560
        } else {
            results560
        }
    }

    private func empty560(_ title: String, _ sub: String) -> some View {
        VStack(spacing: 6) {
            Image(systemName: "books.vertical").font(.title2).foregroundStyle(Self.lilac560)
            Text(title).font(.system(size: 14.5, weight: .semibold))
            Text(sub).font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.65))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 22)
        .musicGlass(20, tint: AudiobookSheet555.tint.opacity(0.35))
    }

    private func secHead560(_ title: String, trailing: String? = nil,
                            trailingAction: (() -> Void)? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: 17, weight: .bold))
            Spacer(minLength: 8)
            if let trailing {
                if let trailingAction {
                    Button(trailing, action: trailingAction)
                        .font(.system(size: 13)).foregroundStyle(Color.white.opacity(0.5))
                        .buttonStyle(.plain)
                } else {
                    Text(trailing).font(.system(size: 13)).foregroundStyle(Color.white.opacity(0.5))
                }
            }
        }
        .padding(.horizontal, 4)
    }

    private func chip560(_ label: String, icon: String? = nil, on: Bool = false,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            HStack(spacing: 5) {
                if let icon {
                    Image(systemName: icon).font(.system(size: 12, weight: .semibold))
                }
                Text(label).font(.system(size: 14)).lineLimit(1)
            }
            .foregroundStyle(on ? Color(red: 34 / 255, green: 26 / 255, blue: 46 / 255) : Color.white)
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background {
                if on {
                    Capsule().fill(Self.lilac560)
                } else {
                    MusicGlassSurface(shape: Capsule(), tint: AudiobookSheet555.tint.opacity(0.40), clear: true)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }

    // MARK: 空搜：最近搜索 / 快速筛选 / 推荐看看

    @ViewBuilder private var home560: some View {
        if !history560.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                secHead560("最近搜索", trailing: "清除") {
                    history560 = []
                    UserDefaults.standard.removeObject(forKey: Self.historyKey560)
                }
                RadioFlow(spacing: 8) {
                    ForEach(history560, id: \.self) { h in
                        chip560(h, icon: "clock") { q = h }
                    }
                }
            }
        }
        VStack(alignment: .leading, spacing: 10) {
            secHead560("快速筛选", trailing: "共 \(books.count) 本")
            HStack(spacing: 8) {
                ForEach([AudiobookFilter.listening, .notStarted, .finished, .favorite]) { f in
                    chip560(f.title, on: quick560 == f) {
                        quick560 = quick560 == f ? nil : f
                    }
                }
                Spacer(minLength: 0)
            }
        }
        if let f = quick560 {
            let list: [MusicAlbum] = quickBooks560(f)
            if list.isEmpty {
                empty560("没有\(f.title)的书", "换个筛选看看")
            } else {
                groupCard560(list.map { AnyView(bookRow560($0)) })
            }
        } else if !recommend560.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                secHead560("推荐看看", trailing: "换一批 ↻") {
                    recOffset560 += 4
                }
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12), count: 4),
                          alignment: .leading, spacing: 12) {
                    ForEach(recommend560) { b in recommendCard560(b) }
                }
            }
        }
    }

    private func recommendCard560(_ b: MusicAlbum) -> some View {
        let side: CGFloat = max((min(width560 - 32, 640) - 36) / 4, 64)
        return NavigationLink(value: BookZoom.route(b.id, "bsearch", cover: b.cover)) {
            VStack(alignment: .leading, spacing: 6) {
                AudiobookCoverGlass(corner: 10, inset: 4) {
                    MusicCover(cover: b.cover, size: side - 8, corner: 9, gen: (b.title, b.artist))
                }
                Text(b.title).font(.system(size: 13))
                    .lineLimit(1).truncationMode(.tail)
                Text("\(b.tracks.count) 章").font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.55))
            }
            .frame(width: side, alignment: .leading)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    // MARK: 结果：全部 / 书名 / 作者 / 章节

    @ViewBuilder private var results560: some View {
        HStack(spacing: 8) {
            ForEach(Tab560.allCases, id: \.self) { t in
                chip560(t.rawValue, on: tab560 == t) { tab560 = t }
            }
            Spacer(minLength: 0)
        }
        let titles: [MusicAlbum] = titleHits560
        let authors: [MusicAlbum] = authorHits560
        let chapters: [ChapterHit] = chapterHits
        let showTitle: Bool = (tab560 == .all || tab560 == .title) && !titles.isEmpty
        let showAuthor: Bool = (tab560 == .all || tab560 == .author) && !authors.isEmpty
        let showChapter: Bool = (tab560 == .all || tab560 == .chapter) && !chapters.isEmpty
        if !showTitle && !showAuthor && !showChapter {
            empty560("没有找到有声书", "换个书名、作者或章节名试试")
        } else {
            if showTitle {
                VStack(alignment: .leading, spacing: 10) {
                    secHead560("书名 · \(titles.count) 本")
                    groupCard560(titles.map { AnyView(bookRow560($0)) })
                }
            }
            if showAuthor {
                VStack(alignment: .leading, spacing: 10) {
                    secHead560("作者 · \(authors.count) 本")
                    groupCard560(authors.map { AnyView(bookRow560($0)) })
                }
            }
            if showChapter {
                VStack(alignment: .leading, spacing: 10) {
                    secHead560("章节 · \(chapters.count) 章")
                    groupCard560(chapters.map { AnyView(chapterRow560($0)) })
                }
            }
        }
    }

    /// 组卡：行 + 0.5 分隔线（左距 78 不贯穿封面），整块玻璃在内容后
    private func groupCard560(_ rows: [AnyView]) -> some View {
        VStack(spacing: 0) {
            ForEach(Array(rows.enumerated()), id: \.offset) { i, row in
                row
                if i < rows.count - 1 {
                    Rectangle().fill(Color.white.opacity(0.13))
                        .frame(height: 0.5)
                        .padding(.leading, 78)
                }
            }
        }
        .musicGlass(20, tint: AudiobookSheet555.tint.opacity(0.35))
    }

    /// 命中词浅紫高亮（HTML mark）
    private func marked560(_ text: String) -> AttributedString {
        var out = AttributedString(text)
        let t: String = trimmed
        guard !t.isEmpty,
              let r = text.range(of: t, options: [.caseInsensitive]),
              let ar = Range(r, in: out) else { return out }
        out[ar].foregroundColor = Self.lilac560
        return out
    }

    private func bookSub560(_ b: MusicAlbum) -> String {
        var parts: [String] = []
        let author: String = AudiobookText.author(b)
        if author != "\(b.tracks.count) 章" { parts.append(author) }
        parts.append("\(b.tracks.count) 章")
        if prefs.get(b.id).archived { parts.append("已归档") }
        return parts.joined(separator: " · ")
    }

    private func bookRow560(_ b: MusicAlbum) -> some View {
        let now: Bool = player.current.map { $0.albumKey == b.id } ?? false
        return HStack(spacing: 12) {
            NavigationLink(value: BookZoom.route(b.id, "bsearch", cover: b.cover)) {
                HStack(spacing: 12) {
                    AudiobookCoverGlass(corner: 10, inset: 4) {
                        MusicCover(cover: b.cover, size: 44, corner: 9, gen: (b.title, b.artist))
                    }
                    VStack(alignment: .leading, spacing: 3) {
                        Text(marked560(b.title))
                            .font(.system(size: 16))
                            .foregroundStyle(now ? AudiobookTheme.pink : Color.white)
                            .lineLimit(1).truncationMode(.tail)
                        Text(bookSub560(b))
                            .font(.system(size: 12.5)).foregroundStyle(Color.white.opacity(0.55))
                            .lineLimit(1).truncationMode(.tail)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .simultaneousGesture(TapGesture().onEnded { record560(trimmed) })
            Button {
                record560(trimmed)
                if now {
                    player.toggle()
                } else if !b.tracks.isEmpty {
                    player.play(b.tracks, start: BookStats.resumeIndex(b))
                }
            } label: {
                Image(systemName: now && player.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 34, height: 34)
                    .musicGlassCircle(now, tint: AudiobookTheme.pink)
            }
            .buttonStyle(.plain)
            .accessibilityLabel(now && player.playing ? "暂停" : "播放\(b.title)")
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 72)
    }

    private func chapterRow560(_ x: ChapterHit) -> some View {
        let now: Bool = player.current?.id == x.track.id
        let frac: Double = MusicResume.shared.progress(x.track.id) ?? 0
        return Button {
            record560(trimmed)
            if now {
                player.toggle()
            } else {
                player.play(x.book.tracks, start: x.index)
            }
        } label: {
            HStack(spacing: 12) {
                AudiobookCoverGlass(corner: 10, inset: 4) {
                    MusicCover(cover: x.book.cover, size: 44, corner: 9, gen: (x.book.title, x.book.artist))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text(marked560(x.track.title))
                        .font(.system(size: 16))
                        .foregroundStyle(now ? AudiobookTheme.pink : Color.white)
                        .lineLimit(1).truncationMode(.tail)
                    Text("\(x.book.title) · 第 \(x.index + 1) 章")
                        .font(.system(size: 12.5)).foregroundStyle(Color.white.opacity(0.55))
                        .lineLimit(1).truncationMode(.tail)
                    if frac > 0 && frac < 1 {
                        ZStack(alignment: .leading) {
                            Capsule().fill(Color.white.opacity(0.15))
                            Capsule().fill(Self.lilac560)
                                .frame(width: 120 * frac)
                        }
                        .frame(width: 120, height: 3)
                        .padding(.top, 3)
                    }
                }
                Spacer(minLength: 0)
                Image(systemName: now && player.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .frame(width: 34, height: 34)
                    .musicGlassCircle(now, tint: AudiobookTheme.pink)
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 72)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
