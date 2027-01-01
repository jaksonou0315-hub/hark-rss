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
        /// 851 跳过片头/片尾哨兵：-1 = 本书明确不跳过（压过全局默认），
        /// 0 / 缺失 = 跟随全局默认，>0 = 本书单独秒数。旧存档的 0 按跟随全局读。
        var intro: Double = 0
        var outro: Double = 0
        var pinned = false
        var archived = false
        /// 933 始终保持离线（真开关，持久化）：开着的书缺集自动补缓存，
        /// 新扫到的章节进有声书首页时补齐；关掉只停自动补，不删已缓存
        var keepOffline933 = false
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
    /// 941 books.json 损坏且备份失败：暂停写入保住原文件，绝不拿空表覆盖
    private var saveBlocked941 = false
    private var writeToastAt941: Date?
    private static let saveQueue941 = DispatchQueue(label: "bookprefs.save941", qos: .utility)

    private init() {
        ChannelDirs.adopt(ChannelDirs.music.appendingPathComponent("books.json"), Self.file)
        var notice941: String?
        let fm = FileManager.default
        if fm.fileExists(atPath: Self.file.path) {
            if let d = try? Data(contentsOf: Self.file),
               let sv = try? JSONDecoder().decode(Saved.self, from: d) {
                books = sv.books; marks = sv.marks
            } else {
                // 941 文件在但解不开（或读不出）：先备份带时间戳副本，再逐条抢救
                // （坏的那本书/那组书签丢、其余全留），不清库；备份都失败就暂停写入
                let backup = Self.file.deletingLastPathComponent()
                    .appendingPathComponent("books-corrupt-\(Self.stamp941()).json")
                do { try fm.copyItem(at: Self.file, to: backup) }
                catch { saveBlocked941 = true }
                if let d = try? Data(contentsOf: Self.file) { salvage941(d) }
                notice941 = saveBlocked941
                    ? "有声书设置文件损坏且备份失败，已暂停写入以免覆盖原文件；抢救回 \(books.count) 本书的设置"
                    : "有声书设置文件损坏，已备份原文件并抢救回 \(books.count) 本书的设置"
            }
        }
        rebuildSets()
        if let notice941 {
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 1_500_000_000)
                MusicToast851.shared.show(notice941, seconds: 6)
            }
        }
    }

    nonisolated static func stamp941() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.dateFormat = "yyyyMMdd-HHmmss"
        return f.string(from: Date())
    }

    /// 941 逐条抢救：顶层解不开时按字段拆，books/marks 各自逐条解
    private func salvage941(_ d: Data) {
        let dec = JSONDecoder()
        guard let obj = try? JSONSerialization.jsonObject(with: d),
              let dict = obj as? [String: Any] else { return }
        if let raw = dict["books"] as? [String: Any] {
            for (k, v) in raw {
                guard let data = try? JSONSerialization.data(withJSONObject: v),
                      let b = try? dec.decode(Book.self, from: data) else { continue }
                books[k] = b
            }
        }
        if let raw = dict["marks"] as? [String: Any] {
            for (k, v) in raw {
                guard let arr = v as? [Any] else { continue }
                let secs = arr.compactMap { ($0 as? NSNumber)?.doubleValue }
                if !secs.isEmpty { marks[k] = secs.sorted() }
            }
        }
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
        if v < 0 { return 0 }
        return v > 0 ? v : Self.defaultIntro
    }
    func outro(for id: String) -> Double {
        let v = get(id).outro
        if v < 0 { return 0 }
        return v > 0 ? v : Self.defaultOutro
    }
    /// 851 跳过选项行文案（两处菜单共用口径）：跟随全局要显示全局实际值
    static func skipTitle851(_ v: Double, global: Double) -> String {
        if v < 0 { return "不跳过" }
        if v == 0 { return global > 0 ? "跟随全局（\(Int(global)) 秒）" : "跟随全局（关）" }
        return "\(Int(v)) 秒"
    }

    func update(_ id: String, _ f: (inout Book) -> Void) {
        var b = get(id)
        let wasGroup = (b.asMusic, b.asBook, b.hidden)
        f(&b)
        books[id] = b == Book() ? nil : b
        persist()
        if wasGroup != (b.asMusic, b.asBook, b.hidden) { MusicStore.shared.regroup() }
    }

    /// 933 保持离线的书补齐缺集（进有声书首页/开开关时调）：只排没缓存的，
    /// 已在下载队列的不重复排；没有缺集静默，不打扰
    func enforceKeepOffline933(books: [MusicAlbum]) {
        let off = MusicOffline.shared
        var missing: [MusicTrack] = []
        for b in books where get(b.id).keepOffline933 {
            missing += b.tracks.filter { !off.isCached($0) && !off.downloading.contains($0.id) }
        }
        guard !missing.isEmpty else { return }
        off.download(missing)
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
            // 851 合并：有单独秒数取大；都没有秒数时明确不跳过（-1）压过跟随全局（0）
            t.intro = max(t.intro, b.intro) > 0 ? max(t.intro, b.intro) : min(t.intro, b.intro)
            t.outro = max(t.outro, b.outro) > 0 ? max(t.outro, b.outro) : min(t.outro, b.outro)
            t.pinned = t.pinned || b.pinned; t.archived = t.archived || b.archived
            t.keepOffline933 = t.keepOffline933 || b.keepOffline933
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

    /// 851 返回是否真的新增（2 秒内已有书签算重复，不重复加）
    @discardableResult
    func addMark(_ trackId: String, _ sec: Double) -> Bool {
        var m = marks[trackId] ?? []
        guard !m.contains(where: { abs($0 - sec) < 2 }) else { return false }
        m.append(sec); m.sort()
        marks[trackId] = m
        persist()
        return true
    }
    func removeMark(_ trackId: String, _ sec: Double) {
        marks[trackId]?.removeAll { $0 == sec }
        if marks[trackId]?.isEmpty == true { marks[trackId] = nil }
        persist()
    }

    private func persist() {
        // 941 损坏备份失败暂停写：改动只留内存并明说，原文件不被覆盖
        if saveBlocked941 {
            noteWriteToast941("有声书设置文件损坏且备份失败，已暂停写入，原文件未被覆盖")
            return
        }
        let s = Saved(books: books, marks: marks)
        let url = Self.file
        // 941 串行队列写（旧 detached 并发写可能旧盖新）；失败明说不静默
        Self.saveQueue941.async {
            var err941: String?
            do {
                try FileManager.default.createDirectory(at: url.deletingLastPathComponent(), withIntermediateDirectories: true)
                let d = try JSONEncoder().encode(s)
                try d.write(to: url, options: .atomic)
            } catch { err941 = error.localizedDescription }
            if let err941 {
                Task { @MainActor in
                    BookPrefs.shared.noteWriteToast941("有声书设置保存失败：\(err941)（改动还在，下次改动会重试）")
                }
            }
        }
    }

    private func noteWriteToast941(_ text: String) {
        let now = Date()
        if let at = writeToastAt941, now.timeIntervalSince(at) < 30 { return }
        writeToastAt941 = now
        MusicToast851.shared.show(text, seconds: 6)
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

/// 1001 有声书 Form/List 弹窗（编辑标签/这本书信息/文字稿/单集编辑）去海军蓝
/// 旧海军蓝底，统一现行 glass787 深玻璃口径：不设背景露系统玻璃
/// sheet 底、分组卡由 glassRows 走白 7.5% 分支、主字 16、行高 48、边距随
/// 分组、字号锁定（同 934 musicSheetPage785 深分支；有声书恒深底不随
/// 白页标记翻白，故不走 785 的翻色分支）。
private extension View {
    func audiobookSheetGlass1001() -> some View {
        scrollContentBackground(.hidden)
            .environment(\.colorScheme, .dark)
            .environment(\.isWhitePage758, false)
            .environment(\.isSheetGlass787, true)
            .toolbarColorScheme(.dark, for: .navigationBar)
            .preferredColorScheme(.dark)
            .tint(.white)
            .font(.system(size: 16))
            .environment(\.defaultMinListRowHeight, 48)
            .listSectionSpacing(18)
            .dynamicTypeSize(.large)   // 字号锁定不跟系统文字大小变
    }
}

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
                    TextField("书名", text: $title).tint(.textSelection833)
                    TextField("作者", text: $author).tint(.textSelection833)
                    TextField("演播（不填就不改）", text: $narrator).tint(.textSelection833)
                    TextField("年份", text: $year).tint(.textSelection833).keyboardType(.numberPad)
                } footer: { Text("只改 App 里的信息，不改网盘上的文件。改过之后重新扫描、读标签都不会覆盖。") }
            }.glassRows() }.audiobookSheetGlass1001()   // 1001 去海军蓝底，统一 glass787 深玻璃（同 788 菜单）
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
        .dynamicTypeSize(.large)   // 791 有声书表单字号锁定，不跟系统文字大小变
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
                    // 933 有声书相册换封面失败明说（原全静默）
                    if let d = try? await it.loadTransferable(type: Data.self) {
                        if MusicStore.shared.setAlbumCover(bookId, data: d, manual: true) {
                            MusicPlayer.shared.refreshInfo(MusicStore.allTracks.filter { $0.albumKey == bookId })
                            MusicToast851.shared.show("封面已更换")
                        } else {
                            MusicToast851.shared.show("这张图用不了，换一张试试", seconds: 3.5)
                        }
                    } else {
                        MusicToast851.shared.show("没能读取这张照片，封面没换", seconds: 3.5)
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
            }.glassRows() }.audiobookSheetGlass1001()   // 1001 去海军蓝底，统一 glass787 深玻璃（同 788 菜单）
            .navigationTitle("这本书信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
        .dynamicTypeSize(.large)   // 791 字号锁定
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
    private var heroSide: CGFloat { (hSize442 == .regular && shelfWidth442 >= 560 ? 132 : 112) * compactK }   // 664 继续卡封面112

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
                        VStack(spacing: 1) {   // 668 标题居中+数量，加载中不先报数
                            Text("我的有声书").font(.system(size: 17, weight: .bold)).foregroundStyle(Color.white)
                            Text(store.scanning != nil ? "加载中…" : "共 \(shelfCount) 部\(showArchived ? " · 已归档" : "")")
                                .font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.55))
                        }
                        .lineLimit(1)
                        Spacer(minLength: 0)
                        Color.clear.frame(width: 44, height: 44)   // 668 右侧等宽占位保标题居中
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
                .frame(maxWidth: 900)   // 978 有声书主页封顶居中，同全部书库（背景分页层全宽；量宽量封顶后列数才对；手机不变）
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
                    if abs(w - shelfWidth442) > 0.5 { shelfWidth442 = w }
                }
                .frame(maxWidth: .infinity)
            }
        }
        .onAppear {
            Task { await AudiobookTint.shared.update(hero?.cover) }
            prefs.enforceKeepOffline933(books: liveBooks)   // 933 新章节自动补离线缓存
        }
        .onChange(of: hero?.cover) { _, c in Task { await AudiobookTint.shared.update(c) } }
        // 933 首页开着时扫描完成扫到新章节：当场补离线缓存（原要等下次进页）
        .onChange(of: bookStore.scanning) { _, now in
            if now == nil { prefs.enforceKeepOffline933(books: liveBooks) }
        }
        .sheet(item: $edit) { b in BookEditSheet(book: b) { _ in }.sheetSize623(.large, corner787: 38) }
        .modifier(BookCoverPhotoPicker(isPresented: $pickPhoto, bookId: coverFor ?? ""))
        .task { await AudiobookImport.autoCheck() }
        .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
            Task { await AudiobookImport.autoCheck() }
            prefs.enforceKeepOffline933(books: liveBooks)   // 933 回前台也补缺集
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
        return HStack(alignment: .center, spacing: 16) {
            heroCover(b)
            VStack(alignment: .leading, spacing: 6 * compactK) {
                Text("继续收听").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color(red: 0.70, green: 0.66, blue: 1.0))   // 664
                heroInfo(b, playing: isCur && player.playing)
                AudiobookBar(value: st.fraction, color: .white, height: 3)   // 664 进度白
                HStack {
                    Text("第 \(chapter) 章")
                    Spacer()
                    Text(remain)
                }
                .font(.system(size: 13).monospacedDigit()).foregroundStyle(Color.white.opacity(0.65)).lineLimit(1)
            }
            .frame(maxWidth: .infinity, alignment: .leading)
        }
        .padding(14 * compactK)
        .flatCard664(24)   // 664 平底卡去玻璃
        .animation(.easeInOut(duration: 0.45), value: b.id)
        .onLongPressGesture(minimumDuration: 0.45) { showBookSheet555(b) }
    }

    private func heroCover(_ b: MusicAlbum) -> some View {
        NavigationLink(value: BookZoom.route(b.id, "bcont", cover: b.cover)) {
            MusicCover(cover: b.cover, size: heroSide, corner: 14, gen: (b.title, b.artist))   // 664 去厚玻璃框
                .bookZoomSource(BookZoom.src(b.id, "bcont"), corner: 14)
                .id(b.id)
                .transition(.opacity)
                .shadow(color: Color.black.opacity(0.35), radius: 12, y: 8)
        }
        .buttonStyle(.plain)
    }

    private func heroInfo(_ b: MusicAlbum, playing: Bool) -> some View {
        HStack(alignment: .center, spacing: 12) {
            NavigationLink(value: BookZoom.route(b.id, "bcont", cover: b.cover)) {
                VStack(alignment: .leading, spacing: 4) {
                    Text(b.title.displayBookTitle664).font(.system(size: 17, weight: .bold)).lineLimit(1).minimumScaleFactor(0.75)
                    Text(categoryText(b)).font(.system(size: 13)).foregroundStyle(Color.white.opacity(0.6)).lineLimit(1).minimumScaleFactor(0.8)
                }
                .frame(maxWidth: .infinity, alignment: .leading)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button { playHero(b) } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 18)).foregroundStyle(Color.black)   // 664 白色实心播放键
                    .contentTransition(.symbolEffect(.replace))
                    .frame(width: 44 * compactK, height: 44 * compactK)
                    .background(Circle().fill(Color.white))
            }
            .buttonStyle(.plain)
            .accessibilityLabel(playing ? "暂停" : "播放").hit44(max(1, (44 - 44 * compactK) / 2))   // 663 继续卡播放钮扩命中区，视觉不变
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
                MusicCover(cover: b.cover, size: 64 * compactK, corner: 10, gen: (b.title, b.artist))   // 664 去玻璃框
                    .bookZoomSource(BookZoom.src(b.id, "bnew"), corner: 10)
                    .shadow(color: Color.black.opacity(0.35), radius: 12, y: 8)
                    .overlay(alignment: .topTrailing) { if isNew { newBadge(accent) } }
                VStack(alignment: .leading, spacing: 3) {
                    Text(b.title.displayBookTitle664).font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.8)
                    Text(categoryText(b)).font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.6)).lineLimit(1).minimumScaleFactor(0.8)
                    Text(line).font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.5)).lineLimit(1).minimumScaleFactor(0.8)
                }
                Spacer(minLength: 0)
            }
            .padding(10)
            .frame(width: 250, alignment: .leading)   // 664 最近导入卡250
            .flatCard664(18)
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
        // 668 筛选（主页传进来保持一致）+ 排序 Menu + 三列网格（iPad 多列保留）
        return VStack(alignment: .leading, spacing: 10) {
            filterChips()
            HStack {
                Spacer(minLength: 0)
                sortMenu
            }
            if shelf.isEmpty {
                Text(emptyText).font(.footnote).foregroundStyle(Color.white.opacity(0.62))
                    .frame(maxWidth: .infinity).padding(.vertical, 30)
            } else {
                LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 12, alignment: .top), count: colCount442),
                          alignment: .leading, spacing: 16) {
                    ForEach(shelf) { b in shelfCard(b, accent: accent, row: "blib", fullStyle: true) }
                }
            }
        }
        .padding(.top, 4)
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
                Text("显示更多").font(.system(size: 15, weight: .semibold))
                Text("共 \(total) 部").font(.system(size: 14)).foregroundStyle(Color.white.opacity(0.55))
                Spacer(minLength: 0)
                Image(systemName: "chevron.right").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white.opacity(0.5))
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 16)
            .frame(height: 50 * compactK)   // 664 显示更多高50
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
            .flatCard664(16)
        }
        .buttonStyle(.plain)
        .hit44(max(1, (44 - 50 * compactK) / 2))   // 663 显示更多扩命中区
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
                Text("最近添加").tag(1)
                Text("最近收听").tag(0)
                Text("书名").tag(2)
            }
            Button { showArchived.toggle() } label: {
                Label(showArchived ? "回到书架" : "查看已归档", systemImage: "archivebox")
            }
            if !prefs.hiddenKeys.isEmpty {
                Button { prefs.restoreHidden() } label: { Label("恢复从 App 移除的书（\(prefs.hiddenKeys.count)）", systemImage: "arrow.uturn.backward") }
            }
        } label: {
            if fullLibrary {
                Label(sortTitle, systemImage: "arrow.up.arrow.down")
                    .font(.system(size: 13)).foregroundStyle(Color.white.opacity(0.6))
            } else {
                Text(sortTitle + " ▾").font(.system(size: 12)).foregroundStyle(.secondary)
            }
        }
        .hit44(12)   // 663 排序小字扩命中区
    }

    /// 802 五颗筛选胶囊等宽均分一屏完整露出（原横滑 fixedSize，
    /// 系统大字体下总宽溢出、最后一颗「收藏」被屏切；440 屏内容宽 408，
    /// 间距 8×4 后每颗 75.2，390 屏每颗 65.2，三字 15pt 约 45 不挤）
    private func filterChips() -> some View {
        HStack(spacing: 8) {
            ForEach(AudiobookFilter.allCases) { f in filterChip(f) }
        }
        .frame(maxWidth: 560, alignment: .leading)   // iPad 不拉成巨胶囊
        .dynamicTypeSize(.large)   // 802 字号锁定，不跟系统文字大小变
    }

    private func filterChip(_ f: AudiobookFilter) -> some View {
        let on: Bool = filter == f
        return Button {
            withAnimation(.easeInOut(duration: 0.25)) { filter = f }
        } label: {
            Text(f.title).font(.system(size: 15, weight: on ? .semibold : .regular))   // 664 筛选胶囊
                .lineLimit(1).minimumScaleFactor(0.8)
                .foregroundStyle(on ? Color.black : Color.white.opacity(0.8))
                .padding(.horizontal, 4)
                .frame(maxWidth: .infinity)
                .frame(height: fullLibrary ? 34 : 34 * compactK)
                .background(Capsule().fill(on ? Color.white : Color.white.opacity(0.10)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .frame(maxWidth: .infinity)
        .hit44(max(1, (44 - 34 * compactK) / 2))   // 663 筛选胶囊扩命中区
        .accessibilityAddTraits(on ? .isSelected : [])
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
            VStack(alignment: .leading, spacing: compact ? 6 : (fullStyle ? 2 : 4)) {
                shelfCover(b, now: now, row: row, fullStyle: fullStyle, compact: compact)
                if fullStyle {
                    // 668 书名去后缀不缩小统一省略；分类·状态一行；只有听过才显示进度条
                    Text(b.title.displayBookTitle664)
                        .font(.system(size: 14, weight: .semibold)).lineLimit(1)
                        .foregroundStyle(titleColor)
                        .padding(.top, 6)
                    Text("\(categoryText(b)) · \(statusText(s, value))")
                        .font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.5)).lineLimit(1)
                    if value > 0 && value < 1 {
                        AudiobookBar(value: value, color: .white)
                            .padding(.top, 4)
                    }
                } else {
                    Text(compact ? b.title.displayBookTitle664 : b.title)
                        .font(.system(size: 15, weight: .semibold)).lineLimit(1).minimumScaleFactor(0.7)
                        .foregroundStyle(titleColor)
                    Text(compact ? categoryText(b) : AudiobookText.author(b))
                        .font(.system(size: 12))
                        .foregroundStyle(compact ? Color.white.opacity(0.55) : subColor).lineLimit(1).minimumScaleFactor(0.8)
                    AudiobookBar(value: value, color: compact ? .white : accent)   // 664 书库格进度白
                        .padding(.vertical, compact ? 0 : 3)
                    Text(statusText(s, value)).font(.system(size: 12))
                        .foregroundStyle(compact ? Color.white.opacity(0.55) : statusColor).lineLimit(1).minimumScaleFactor(0.8)
                }
            }
            .frame(maxWidth: .infinity, alignment: .leading)
            .contentShape(Rectangle())
    }

    @ViewBuilder private func shelfCover(_ b: MusicAlbum, now: Bool, row: String = "bshelf", fullStyle: Bool = false, compact: Bool = false) -> some View {
        if compact || fullStyle {
            // 664/668 书库格封面去厚玻璃框：满列宽方形、圆角14、影
            MusicCover(cover: b.cover, size: nil, corner: 14, gen: (b.title, b.artist))
                .modifier(BookZoomSource540(enabled: compact, src: BookZoom.src(b.id, row), corner: 14))
                .overlay { if now { nowOverlay } }
                .shadow(color: Color.black.opacity(0.35), radius: 12, y: 8)
        } else {
            let corner: CGFloat = fullStyle ? 14 : 10
            AudiobookCoverGlass(corner: corner, inset: fullStyle ? 6 : 5) {
                MusicCover(cover: b.cover, size: nil, corner: corner, gen: (b.title, b.artist))
                    .modifier(BookZoomSource540(enabled: !fullStyle, src: BookZoom.src(b.id, row), corner: corner))
                    .overlay { if now { nowOverlay } }
            }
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
        .flatCard664(16)   // 664 空库提示平底去玻璃
    }
}

// MARK: - 有声书播放页

/// 1017 自绘小圆thumb进度条：系统Slider在iOS26呈大白椭圆（用户截图），
/// 1018浅色版墨色细轨+11小圆thumb（白色档零调用已删）；拖动预览、松手提交，支持无障碍增减。
struct RoundSlider1017: View {
    var fraction: Double
    var enabled = true
    var white1058 = false   // 1058 手机400版深底：白轨白thumb（默认墨色，iPad/旧调用不变）
    var onScrub: (Double) -> Void
    var onCommit: () -> Void
    @State private var dragFrac1017: Double?
    @GestureState private var active1017 = false   // 取消兜底：手势被系统取消时自动复位，onEnded不来也提交收尾

    var body: some View {
        GeometryReader { g in
            let w = max(g.size.width, 1)
            let f = min(max(dragFrac1017 ?? fraction, 0), 1)
            ZStack(alignment: .leading) {
                Capsule().fill(white1058 ? Color.white.opacity(0.28) : Color.black.opacity(0.15)).frame(height: 2.5)
                Capsule().fill(white1058 ? Color.white : Color(red: 0.12, green: 0.12, blue: 0.12)).frame(width: w * f, height: 2.5)
                Circle().fill(white1058 ? Color.white : Color(red: 0.12, green: 0.12, blue: 0.12)).frame(width: 11, height: 11)
                    .shadow(color: Color.black.opacity(0.35), radius: 3, y: 1)
                    .offset(x: w * f - 5.5)
            }
            .frame(width: w, height: 34, alignment: .leading)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .updating($active1017) { _, state, _ in state = true }
                .onChanged { v in
                    guard enabled else { return }
                    let nf = min(max(Double(v.location.x / w), 0), 1)
                    dragFrac1017 = nf
                    onScrub(nf)
                }
                .onEnded { _ in
                    guard enabled, dragFrac1017 != nil else { return }
                    onCommit()
                    dragFrac1017 = nil
                })
            .onChange(of: active1017) { _, v in
                // 手势取消（来电/系统打断）onEnded不回调：GestureState复位时补提交，
                // dragFrac已清说明onEnded已处理，不重复提交
                if !v, dragFrac1017 != nil { onCommit(); dragFrac1017 = nil }
            }
        }
        .frame(height: 34)
        .opacity(enabled ? 1 : 0.4)
        .accessibilityElement(children: .ignore)
        .accessibilityAdjustableAction { dir in
            guard enabled else { return }
            onScrub(min(max(fraction + (dir == .increment ? 0.05 : -0.05), 0), 1))
            onCommit()
        }
    }
}

/// 1058 手机400版配色：封面主色饱和×1.4+0.15封顶0.9、亮度至少0.72（灰图白0.82、无封面青绿兜底），
/// 渐变上混白42%再混海军蓝38%/中混海军蓝55%/下混黑72%；播放圆取 palette.button 平面色、
/// 图标按亮度取白/黑；弹窗实底为中段色再压黑35%。纯色计算，无玻璃无模糊。
struct Book400Look1058 {
    var top: Color
    var mid: Color
    var bottom: Color
    var glow: Color
    var button: Color
    var buttonInk: Color
    var sheet: Color

    private typealias RGB1058 = (r: Double, g: Double, b: Double)
    private static func mix1058(_ a: RGB1058, _ b: RGB1058, _ f: Double) -> RGB1058 {
        (a.r + (b.r - a.r) * f, a.g + (b.g - a.g) * f, a.b + (b.b - a.b) * f)
    }
    private static func color1058(_ c: RGB1058) -> Color { Color(red: c.r, green: c.g, blue: c.b) }
    private static func rgb1058(_ ui: UIColor) -> RGB1058 {
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        ui.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (Double(r), Double(g), Double(b))
    }

    static func make(_ pal: AlbumPalette?) -> Book400Look1058 {
        let src = pal ?? AlbumPalette(r: 0.10, g: 0.52, b: 0.47)   // 无封面青绿兜底
        var h: CGFloat = 0, sat: CGFloat = 0, v: CGFloat = 0, a: CGFloat = 0
        UIColor(red: src.r, green: src.g, blue: src.b, alpha: 1)
            .getHue(&h, saturation: &sat, brightness: &v, alpha: &a)
        let base: RGB1058 = (pal != nil && sat < 0.08)
            ? (0.82, 0.82, 0.82)   // 灰图白0.82
            : rgb1058(UIColor(hue: h, saturation: min(sat * 1.4 + 0.15, 0.9),
                              brightness: max(v, 0.72), alpha: 1))
        let navy: RGB1058 = (0.039, 0.071, 0.251)
        let white: RGB1058 = (1, 1, 1)
        let black: RGB1058 = (0, 0, 0)
        let top = mix1058(mix1058(base, white, 0.42), navy, 0.38)
        let mid = mix1058(base, navy, 0.55)
        let bottom = mix1058(base, black, 0.72)
        // 播放圆：palette.button 口径（灰图白0.9；有色饱和提亮、亮度0.82），无封面用青绿主色提亮
        let btn: RGB1058 = (pal != nil && sat < 0.08)
            ? (0.9, 0.9, 0.9)
            : rgb1058(UIColor(hue: h, saturation: min(max(sat * 1.25, 0.3), 0.62),
                              brightness: 0.82, alpha: 1))
        let lum = 0.2126 * btn.r + 0.7152 * btn.g + 0.0722 * btn.b
        return Book400Look1058(top: color1058(top), mid: color1058(mid),
                               bottom: color1058(bottom), glow: color1058(top),
                               button: color1058(btn),
                               buttonInk: lum > 0.55 ? Color.black : Color.white,
                               sheet: color1058(mix1058(mid, black, 0.35)))
    }
}

struct AudiobookNowPlayingView: View {
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var user = MusicUserData.shared
    @ObservedObject private var store = MusicStore.books      // 1.23.188 有声书库（扫描 / 读标签提示）
    @ObservedObject private var musicStore = MusicStore.shared      // 标记为有声书的专辑还在音乐库，变了也要刷新
    @ObservedObject private var prefs = BookPrefs.shared
    @Environment(\.dismiss) private var dismiss
    @State private var scrub: Double?
    @Environment(\.horizontalSizeClass) private var hSize1019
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
    @State private var toastTrack667: String?   // 667 书签 toast（点加 + 撤销）
    @State private var toastSec667: Double = 0
    @State private var toastDup851 = false   // 851 重复书签：如实提示且不给撤销（免得删掉旧书签）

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
    /// 播放页中间显示文字稿（代替封面）
    private var inlineText: Bool { ex.bookText }
    @State private var savedLines: [TranscriptJob.Line] = []
    @State private var scrollTop1017 = true   // 滚动偏移在顶（<=0）：只有此时下拉才接collapseDrag，滚下去先滚回顶不误收起
    @State private var palette1058: AlbumPalette?   // 1058 手机400版封面主色（iPad不读此状态，版式零变化）
    @State private var paletteKey1058 = ""

    var body: some View {
        let t = player.current
        let book = bookFor(t)
        let idx: Int = t.flatMap { tr in book?.tracks.firstIndex { $0.id == tr.id } } ?? player.index
        let total: Int = book?.tracks.count ?? player.queue.count
        let st = book.map { BookStats.listened($0) }
        let dur: Double = max(player.duration, 1)
        let cover: String? = t?.cover ?? book?.cover
        let tid: String = t?.id ?? ""
        let coverKey: String = tid + "|" + (cover ?? "")
        let jobKey: String = tid + (job.running ? "r" : "d")
        mainStack(t, book: book, idx: idx, total: total, st: st, dur: dur, cover: cover)
        .task(id: coverKey) {
            if let t { ex.reportBookCover(t.id, cover) }
            await loadPalette1058(cover)
        }
        .environment(\.colorScheme, .dark)
        .overlay {
            // 1.23.555 播放页三点 / 目录 / 睡眠定时改底部弹窗（深紫，布局背景不动）
            if showToc, let book {
                TocSheet555(book: book, tint1058: phone4001058 ? look1058(cover: cover).sheet : nil) {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { showToc = false }
                }
            }
            if showSleep555 {
                SleepSheet555(chapterRemaining: max(0, (player.duration - player.elapsed)
                                                   / Double(max(player.bookRate, 0.1))),
                              tint1058: phone4001058 ? look1058(cover: cover).sheet : nil) {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { showSleep555 = false }
                }
            }
            if showMore555 {
                MusicSheet552(tint: phone4001058 ? look1058(cover: cover).sheet : AudiobookSheet555.tint,
                              size623: .height667(330),
                              neutral667: true,
                              glass787: !phone4001058,
                              flat1058: phone4001058 ? look1058(cover: cover).sheet : nil,
                              onClose: { closeMore555() }) {
                    playerSheet555(t, book: book, idx: idx, total: total)
                }
            }
        }
        .overlay(alignment: .bottom) {
            // 667 书签 toast：白胶囊 + 撤销，3 秒自动消失
            if let toastId = toastTrack667 {
                HStack(spacing: 8) {
                    Image(systemName: "bookmark.fill")
                    Text(toastDup851
                         ? "\(MusicTime.text(toastSec667)) 附近已有书签"
                         : "已在 \(MusicTime.text(toastSec667)) 添加书签")
                    if !toastDup851 {
                        Button("撤销") {
                            // 851 只删本次新增的这一条（重复时根本不出现撤销钮）
                            prefs.removeMark(toastId, toastSec667)
                            withAnimation(.easeInOut(duration: 0.25)) { toastTrack667 = nil }
                        }
                        .fontWeight(.bold)
                        .foregroundStyle(Color(red: 0.42, green: 0.35, blue: 0.80))
                        .buttonStyle(.plain).hit44(10)
                    }
                }
                .font(.system(size: 15, weight: .semibold))
                .foregroundStyle(Color.black)
                .padding(.horizontal, 18).frame(height: 44)
                .background(Capsule().fill(Color.white))
                .shadow(color: .black.opacity(0.4), radius: 15, y: 10)
                .padding(.bottom, 120)
                .transition(.move(edge: .bottom).combined(with: .opacity))
            }
        }
        .animation(.easeInOut(duration: 0.25), value: toastTrack667)
        .modifier(BookCoverPhotoPicker(isPresented: $pickPhoto555, bookId: book?.id ?? ""))
        .sheet(isPresented: $showTranscript) { if let t { TranscriptSheet(track: t).sheetSize623(.fixed, corner787: 38) } } // 608 无档位短列表补三分之一可上拉
        .onChange(of: tid) { _, _ in savedLines = []; scrub = nil }   // 换章先清旧稿/旧拖动位，不串上一章
        .task(id: jobKey) { savedLines = t.flatMap { TranscriptJob.saved($0.id) } ?? [] }
        .sheet(isPresented: $showInfo) { if let book { BookInfoSheet(book: book).sheetSize623(.fixed, corner787: 38) } } // 608 无档位短列表补三分之一可上拉
        .sheet(item: $edit) { b in BookEditSheet(book: b) { _ in }.sheetSize623(.large, corner787: 38) }
        .sheet(item: $goto) { g in
            NavigationStack {
                MusicRouteView(route: g.route)
                    .navigationDestination(for: MusicRoute.self) { MusicRouteView(route: $0) }
                    .toolbar { ToolbarItem(placement: .topBarLeading) { Button { goto = nil } label: { Image(systemName: "chevron.down") }.accessibilityLabel("收起") } }
            }
            .modifier(MusicDeleteHost())
            .modifier(MusicEditHost())
            .sheetSize623(.large, corner787: 38)   // 623 前往页大弹窗
        }
    }

    // MARK: 1.23.267 文稿态 / 共享封面 / 拖动收起

    /// 封面 ⇄ 文稿态：封面缓慢缩到左上 / 放大回去（同音乐 morphCover 的弹簧）；减弱动态效果时只淡入淡出
    private func flip(_ on: Bool) {
        // 封面⇄文稿态交叉淡入 0.3 秒（减弱动态效果 0.25 秒）
        withAnimation(.easeInOut(duration: reduceMotion ? 0.25 : 0.3)) { ex.bookText = on }
    }


    // 1.23.270 补：主体从 body 拆出（body 只留计算和 sheet）
    @ViewBuilder private func mainStack(_ t: MusicTrack?, book: MusicAlbum?, idx: Int, total: Int, st: (fraction: Double, remaining: Double, done: Int)?, dur: Double, cover: String?) -> some View {
        // 1019 iPad regular走浅色大海报版（竖屏照预览/1020横屏居中+文字稿分栏）；手机1018不动，
        // iPad分屏窄窗（compact）回退手机口径
        if Device.isPad && hSize1019 == .regular {
            padStack1019(t, book: book, idx: idx, total: total, st: st, dur: dur, cover: cover)
        } else {
            phoneStack1058(t, book: book, idx: idx, total: total, st: st, dur: dur, cover: cover)
        }
    }

    // MARK: 1058 手机有声书播放页回退400版去玻璃（1018奶油组件保留给1019/1020 iPad，数值不动）
    // 参考图实测（1125px图→440pt，比例0.391）：边距32；顶栏图标约26、间距约28；
    // 正在收听14字距2；封面255（屏宽58%）圆角4；右栏当前章节13、大数字64serif、
    // /总数16、红点竖线高56点7、全书/剩约14灰；书名32、作者16、演播15灰；
    // 章节行20、上下章图标18；进度轨2.5小圆thumb11、时间14；
    // 主控文字稿27、快退/快进圆箭头32、黑圆播放84白图标32、目录25，五者均布；
    // 底行语速/定时/书签16图标18；音量轨小圆thumb两端喇叭14。
    private var paper1018: Color { Color(red: 0.96, green: 0.94, blue: 0.91) }
    private var ink1018: Color { Color(red: 0.12, green: 0.12, blue: 0.12) }
    private var gray1018: Color { Color(red: 0.41, green: 0.40, blue: 0.38) }   // 纸底对比约5.0:1（原0.45档约4.3不达4.5）

    /// 1058 手机400版判定：与 mainStack 同闸门（iPad regular 走1019/1020，其余手机口径含iPad分屏窄窗）
    private var phone4001058: Bool { !(Device.isPad && hSize1019 == .regular) }

    /// 1058 当前封面400版配色：已取色用状态、未取到先查缓存、都没有青绿兜底（换书交叉淡入在 loadPalette1058）
    private func look1058(cover: String?) -> Book400Look1058 {
        // 1064 状态色缺失时读后来进缓存的色，不被首取失败钉死
        let pal: AlbumPalette? = (paletteKey1058 == (cover ?? "") ? palette1058 : nil)
            ?? AlbumPaletteStore.cached(cover)
        return Book400Look1058.make(pal)
    }

    /// 1058 封面取色（缓存优先，没有就后台算主色进 AlbumPaletteStore，同 NowPlayingBackdrop 书模式口径）
    private func loadPalette1058(_ cover: String?) async {
        let k = cover ?? ""
        guard paletteKey1058 != k else { return }
        var pal: AlbumPalette? = AlbumPaletteStore.cached(k)
        if pal == nil {
            await AlbumPaletteStore.ready()
            pal = AlbumPaletteStore.cached(k)
        }
        if pal == nil, !k.isEmpty,
           let img = await ArtworkManager.shared.image(k, .thumb), let cg = img.cgImage {
            pal = await Task.detached(priority: .utility) { () -> AlbumPalette? in
                AlbumLook.dominant(cg)
            }.value
            if let pal { AlbumPaletteStore.put(pal, k) }
        }
        if Task.isCancelled { return }
        // 1064 取色失败不写 key：封面晚到/换章重跑还能再取，不整本兜底色
        guard pal != nil else { return }
        withAnimation(.easeInOut(duration: reduceMotion ? 0.25 : 0.45)) {
            palette1058 = pal
            paletteKey1058 = k
        }
    }

    // MARK: 1058 手机400版（边距26一屏不滚动：上弹性、下控件钉底；平面白低透明+细描边，无玻璃）
    @ViewBuilder private func phoneStack1058(_ t: MusicTrack?, book: MusicAlbum?, idx: Int, total: Int,
                                             st: (fraction: Double, remaining: Double, done: Int)?,
                                             dur: Double, cover: String?) -> some View {
        let look = look1058(cover: cover)
        let win = Device.windowSize
        // 封面公式：min(屏宽×0.56, 屏高-650, 360)，440屏=246；极短屏下限140防封面消失（靠滚动兜底）
        // 1064 一屏预算少算约40（顶栏/安全区/音量行）：610→650，
        // 非 Max 机型音量行不再沉到屏外靠滚动；440×956 仍宽封顶246不变。
        let coverSide = max(140, min(win.width * 0.56, win.height - 650, 360)).rounded(.down)
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                Capsule().fill(Color.white.opacity(0.35)).frame(width: 40, height: 5)
                    .frame(maxWidth: .infinity)
                    .padding(.top, 2)
                topBar4001058(t, book: book)
                    .padding(.top, 10)
                if inlineText, let t {
                    // 1064 文字稿与封面态同槽高（封面+138，含标题块），
                    // 切态下半控件不下移跳位、一屏不转滚动
                    inlinePanel(t, dark1058: true)
                        .frame(height: coverSide + 138)
                        .padding(.top, 18)
                        .transition(.opacity)
                    Spacer(minLength: 10)
                } else {
                    HStack(spacing: 10) {
                        Text("正在收听").font(.system(size: 13)).tracking(2)
                            .foregroundStyle(Color.white.opacity(0.7))
                        Rectangle().fill(Color.white.opacity(0.25)).frame(height: 1)
                    }
                    .padding(.top, 20)
                    coverRow4001058(t, book: book, idx: idx, total: total, st: st,
                                    cover: cover, side: coverSide)
                        .padding(.top, 18)
                    titleBlock4001058(t, book: book)
                        .padding(.top, 22)
                    Spacer(minLength: 10)
                }
                chapterRow4001058(t, book: book, idx: idx)
                progress4001058(dur: dur)
                    .padding(.top, 6)
                if let e = player.error {
                    Text(e).font(.system(size: 13))
                        .foregroundStyle(Color(red: 1, green: 0.55, blue: 0.5)).lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                } else if let m = statusNote {
                    Text(m).font(.system(size: 13)).foregroundStyle(Color.white.opacity(0.7)).lineLimit(1)
                        .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
                }
                mainRow4001058(look: look)
                    .padding(.top, 14)
                Rectangle().fill(Color.white.opacity(0.15)).frame(height: 1)
                    .padding(.top, 18)
                bottomRow4001058(t, book: book)
                    .padding(.top, 12)
                HStack(spacing: 14) {
                    Image(systemName: "speaker.fill").font(.system(size: 13))
                        .foregroundStyle(Color.white.opacity(0.7))
                    M3VolumeBar(round1017: true, white1058: true)
                    Image(systemName: "speaker.wave.3.fill").font(.system(size: 13))
                        .foregroundStyle(Color.white.opacity(0.7))
                }
                .padding(.top, 8)
            }
            .padding(.horizontal, 26)
            .padding(.top, inOverlay ? 14 : MusicExpandHost.windowInsets.top + 14)
            .padding(.bottom, inOverlay ? 18 : MusicExpandHost.windowInsets.bottom + 18)
            .frame(minHeight: max(0, win.height
                                  - MusicExpandHost.windowInsets.top
                                  - MusicExpandHost.windowInsets.bottom - 32))
        }
        .onScrollGeometryChange(for: CGFloat.self) { g in
            (g.contentOffset.y + g.contentInsets.top).rounded()
        } action: { _, v in scrollTop1017 = v <= 0 }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background { background4001058(look: look, width: win.width) }
        .foregroundStyle(Color.white)
        .buttonStyle(.plain)
        .environment(\.colorScheme, .dark)
        .contentShape(Rectangle())
        .gesture(collapseDrag, including: inOverlay && !inlineText && scrollTop1017 ? .all : .subviews)
        .animation(.easeInOut(duration: 0.3), value: inlineText)
    }

    /// 1058 400版背景：主色深色渐变（上混白42%再混海军蓝38%/中混海军蓝55%/下混黑72%）
    /// + 顶部同色光晕38% + 深蓝压暗上0.10→底0.78；纯平面渐变，无模糊无玻璃
    private func background4001058(look: Book400Look1058, width: CGFloat) -> some View {
        ZStack {
            LinearGradient(stops: [.init(color: look.top, location: 0),
                                   .init(color: look.mid, location: 0.45),
                                   .init(color: look.bottom, location: 1)],
                           startPoint: .top, endPoint: .bottom)
            RadialGradient(colors: [look.glow.opacity(0.38), Color.clear],
                           center: .top, startRadius: 0, endRadius: max(width, 1) * 0.9)
            LinearGradient(colors: [Color(red: 0.02, green: 0.03, blue: 0.10).opacity(0.28),   // 1064 亮封面顶部白图标/文字对比
                                    Color(red: 0.02, green: 0.03, blue: 0.10).opacity(0.78)],
                           startPoint: .top, endPoint: .bottom)
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .accessibilityHidden(true)
    }

    /// 1058 平面圆钮底：白12%填充+白18%细描边（无液态玻璃/material/高光边/辉光）
    private func flatCircle1058(_ d: CGFloat) -> some View {
        Circle().fill(Color.white.opacity(0.12))
            .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 0.5))
            .frame(width: d, height: d)
    }

    @ViewBuilder private func topBar4001058(_ t: MusicTrack?, book: MusicAlbum?) -> some View {
        HStack(spacing: 8) {
            Button { if inOverlay { ex.collapse() } else { dismiss() } } label: {
                ZStack {
                    flatCircle1058(38)
                    Image(systemName: "chevron.down").font(.system(size: 16, weight: .semibold))
                }
                .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("收起播放页")
            Spacer()
            ZStack {
                flatCircle1058(38)
                RoutePickerButton(tint: .white)
                    .frame(width: 22, height: 22)
            }
            .frame(width: 44, height: 44)
            .accessibilityLabel("输出设备").hit44(3)
            if let book {
                let fav = !book.tracks.isEmpty && book.tracks.allSatisfy { user.isFavorite($0.id) }
                Button {
                    for x in book.tracks where user.isFavorite(x.id) == fav { user.toggleFavorite(x.id) }
                } label: {
                    ZStack {
                        flatCircle1058(38)
                        Image(systemName: fav ? "heart.fill" : "heart")
                            .font(.system(size: 17, weight: .regular))
                            .foregroundStyle(fav ? Color(red: 1, green: 0.42, blue: 0.55) : Color.white)
                    }
                    .frame(width: 44, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(fav ? "取消收藏" : "收藏")
            }
            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    showMore555 = true; playerExpand555 = nil
                }
            } label: {
                ZStack {
                    flatCircle1058(38)
                    Image(systemName: "ellipsis").font(.system(size: 16, weight: .semibold))
                }
                .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("更多")
        }
        .foregroundStyle(Color.white)
    }

    @ViewBuilder private func coverRow4001058(_ t: MusicTrack?, book: MusicAlbum?, idx: Int, total: Int,
                                              st: (fraction: Double, remaining: Double, done: Int)?,
                                              cover: String?, side: CGFloat) -> some View {
        HStack(alignment: .top, spacing: 20) {
            // 封面本体圆角6，无外玻璃框；点按切文字稿、横滑换章同1018
            MusicCoverFill(cover: cover, hiRes: true)
                .frame(width: side, height: side)
                .clipped()
                .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
                .shadow(color: Color.black.opacity(0.35), radius: 16, y: 8)
                .opacity(coverHidden ? 0 : 1)
                .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { ex.reportCover($0) }
                .contentShape(Rectangle())
                .onTapGesture { if t != nil { flip(true) } }
                .gesture(coverDrag1017, including: inOverlay ? .all : .subviews)
                .accessibilityElement(children: .ignore)
                .accessibilityLabel("书封面")
                .accessibilityHint("点按显示文字稿")
                .accessibilityAddTraits(.isButton)
                .accessibilityAction { if t != nil { flip(true) } }
            VStack(alignment: .leading, spacing: 0) {
                Text("当前章节").font(.system(size: 13)).tracking(1)
                    .foregroundStyle(Color.white.opacity(0.7))
                    .padding(.top, 6)
                Text("\(idx + 1)").font(.system(size: 40, weight: .regular, design: .serif))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                Text("/ \(total)").font(.system(size: 20))
                    .foregroundStyle(Color.white.opacity(0.7)).monospacedDigit()
                MusicClockView { e in
                    let live: (fraction: Double, remaining: Double)? = book.map {
                        BookStats.live($0, idx: idx, elapsed: scrub ?? e, chapterDuration: player.duration)
                    }
                    let f: Double = min(max(live?.fraction ?? st?.fraction ?? 0, 0), 1)
                    let remain: Double = live?.remaining ?? st?.remaining ?? 0
                    let rail = max(30, (side * 0.28).rounded())
                    VStack(alignment: .leading, spacing: 0) {
                        ZStack(alignment: .topLeading) {
                            Rectangle().fill(Color.white.opacity(0.3)).frame(width: 1, height: rail)
                                .padding(.leading, 3)
                            Circle().fill(Color.red.opacity(0.85)).frame(width: 7, height: 7)
                                .offset(y: (rail - 7) * f)
                        }
                        .frame(height: rail)
                        Text("全书 \(BookStats.percentText(f))")
                            .font(.system(size: 15)).foregroundStyle(Color.white.opacity(0.75))
                            .lineLimit(1).padding(.top, 12)
                        if remain > 0 {
                            Text("剩约 \(BookStats.hours(remain))")
                                .font(.system(size: 15)).foregroundStyle(Color.white.opacity(0.75))
                                .lineLimit(2).minimumScaleFactor(0.8).padding(.top, 4)
                        }
                    }
                }
                .padding(.top, 14)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private func titleBlock4001058(_ t: MusicTrack?, book: MusicAlbum?) -> some View {
        VStack(alignment: .leading, spacing: 0) {
            Text((book?.title ?? t?.album ?? "").displayBookTitle664)
                .font(.system(size: 26, weight: .medium)).tracking(2)
                .lineLimit(2).minimumScaleFactor(0.7)
                .frame(maxWidth: .infinity, alignment: .leading)
            if let a = book?.artist, !a.isEmpty, a != "未知歌手" {
                Text(a).font(.system(size: 15)).foregroundStyle(Color.white.opacity(0.8))
                    .lineLimit(1).padding(.top, 8)
            }
            if let c = t?.artist, !c.isEmpty, c != book?.artist {
                Text(c).font(.system(size: 15)).foregroundStyle(Color.white.opacity(0.65))
                    .lineLimit(1).padding(.top, 5)
            }
        }
    }

    @ViewBuilder private func chapterRow4001058(_ t: MusicTrack?, book: MusicAlbum?, idx: Int) -> some View {
        HStack(spacing: 12) {
            Text("\(idx + 1)").font(.system(size: 20, weight: .semibold)).monospacedDigit()
            Rectangle().fill(Color.white.opacity(0.35)).frame(width: 1, height: 20)
            Text(EpisodeTitle665(raw: t?.title ?? "", bookTitle: book?.title ?? t?.album ?? "").name)
                .font(.system(size: 17, weight: .medium)).lineLimit(1)
            Spacer(minLength: 8)
            Button { player.previous() } label: {
                ZStack {
                    flatCircle1058(40)
                    Image(systemName: "backward.end.fill").font(.system(size: 15))
                }
                .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("上一章")
            Button { player.next() } label: {
                ZStack {
                    flatCircle1058(40)
                    Image(systemName: "forward.end.fill").font(.system(size: 15))
                }
                .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("下一章")
        }
        .foregroundStyle(Color.white)
    }

    @ViewBuilder private func progress4001058(dur: Double) -> some View {
        VStack(spacing: 0) {
            MusicClockView { e in
                RoundSlider1017(fraction: min(max((scrub ?? e) / max(dur, 1), 0), 1),
                                enabled: player.duration > 0, white1058: true,
                                onScrub: { f in scrub = min(f * dur, max(0, player.duration - 1.5)) },
                                onCommit: { if let s = scrub { player.seek(s); scrub = nil } })
                .accessibilityLabel("本章进度")
                .accessibilityValue(Text(player.duration > 0
                    ? "已播 \(MusicTime.text(scrub ?? e))，共 \(MusicTime.text(player.duration))"
                    : "时长未知"))
            }
            MusicClockView { e in
                let cur = scrub ?? e
                HStack {
                    Text(MusicTime.text(cur)).fixedSize().layoutPriority(1)
                    Spacer(minLength: 6)
                    Text(player.duration > 0
                         ? "本章还剩约 \(max(0, Int(((player.duration - cur) / Double(max(player.bookRate, 0.1)) / 60).rounded()))) 分钟"
                         : "时长未知，进度不可拖动")
                        .lineLimit(1).minimumScaleFactor(0.7)
                    Spacer(minLength: 6)
                    Text(player.duration > 0 ? "-" + MusicTime.text(max(0, player.duration - cur)) : "--:--")
                        .fixedSize().layoutPriority(1)
                }
                .font(.system(size: 12).monospacedDigit())
                .foregroundStyle(Color.white.opacity(0.7))
            }
        }
    }

    @ViewBuilder private func mainRow4001058(look: Book400Look1058) -> some View {
        HStack(spacing: 30) {
            Button { player.seek(max(0, player.elapsed - 15)) } label: {
                ZStack {
                    flatCircle1058(54)
                    Image(systemName: "gobackward.15").font(.system(size: 24, weight: .light))
                }
                .frame(width: 54, height: 54).contentShape(Circle())
            }
            .accessibilityLabel("后退15秒")
            Button { player.toggle() } label: {
                ZStack {
                    Circle().fill(look.button)
                        .overlay(Circle().stroke(Color.white.opacity(0.18), lineWidth: 0.5))
                    if player.loading || player.buffering973 {
                        ProgressView().controlSize(.small).tint(look.buttonInk)
                    } else {
                        Image(systemName: player.playing ? "pause.fill" : "play.fill")
                            .font(.system(size: 26, weight: .semibold))
                            .foregroundStyle(look.buttonInk)
                    }
                }
                .frame(width: 68, height: 68).contentShape(Circle())
            }
            .accessibilityLabel(player.loading || player.buffering973 ? "正在缓冲" : (player.playing ? "暂停" : "播放"))
            Button { player.seek(min(player.duration, player.elapsed + 30)) } label: {
                ZStack {
                    flatCircle1058(54)
                    Image(systemName: "goforward.30").font(.system(size: 24, weight: .light))
                }
                .frame(width: 54, height: 54).contentShape(Circle())
            }
            .accessibilityLabel("前进30秒")
        }
        .frame(maxWidth: .infinity)
        .foregroundStyle(Color.white)
    }

    /// 1058 五胶囊标签：图标15+字13，平面白10%+白18%描边；选中态白实底黑字
    private func capsuleLabel4001058(icon: String, text: String, on: Bool = false) -> some View {
        HStack(spacing: 5) {
            Image(systemName: icon).font(.system(size: 15, weight: .light))
            Text(text).font(.system(size: 13, weight: .medium)).lineLimit(1).minimumScaleFactor(0.8)
        }
        .foregroundStyle(on ? Color.black : Color.white)
        .frame(maxWidth: .infinity)
        .frame(height: 40)
        .background(Capsule().fill(on ? Color.white : Color.white.opacity(0.10)))
        .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.5))
        .frame(minHeight: 44)
        .contentShape(Rectangle())
    }

    @ViewBuilder private func bottomRow4001058(_ t: MusicTrack?, book: MusicAlbum?) -> some View {
        HStack(spacing: 8) {
            LockedMenu {
                Picker("语速", selection: Binding(
                    get: { player.bookRate },
                    set: { player.setBookRate($0) })) {
                    ForEach([3, 2.5, 2, 1.75, 1.5, 1.25, 1, 0.75] as [Float], id: \.self) { r in
                        Text("\(String(format: "%g", Double(r))) 倍").tag(r)
                    }
                }
            } label: {
                capsuleLabel4001058(icon: "speedometer",
                                    text: player.bookRate == 1 ? "1×" : String(format: "%g×", Double(player.bookRate)))
            }
            .accessibilityLabel("语速")
            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { showSleep555 = true }
            } label: {
                capsuleLabel4001058(icon: "moon.zzz", text: sleepText)
            }
            .accessibilityLabel(sleepText == "定时" ? "睡眠定时" : sleepText)
            Button { if let t { addBookmark667(t) } } label: {
                capsuleLabel4001058(icon: "bookmark", text: "书签")
            }
            .disabled(t == nil)
            .accessibilityLabel("书签")
            Button {
                if book?.tracks.isEmpty != false {
                    markNote = "这本书还没有章节"
                    MusicToast851.shared.show("这本书还没有章节")
                } else {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { showToc = true }
                }
            } label: {
                capsuleLabel4001058(icon: "list.bullet", text: "目录")
            }
            .accessibilityLabel("目录")
            Button { flip(!inlineText) } label: {
                capsuleLabel4001058(icon: "text.bubble", text: "文字稿", on: inlineText)
            }
            .disabled(t == nil)
            .accessibilityLabel(inlineText ? "收起文字稿" : "文字稿")
        }
    }

    // MARK: 1019 iPad有声书播放页浅色大海报版（用户确认预览：竖屏放大海报控件下拉填满）
    // 竖屏834×1194：边距48内容宽738、封面480左置圆角6、右栏当前章节96serif/
    // 红点竖线140、书名40、主控黑圆100、底行字19，Spacer下拉填满一屏无大片空白。
    // 横屏1020：初始整组660居中，点文字稿左右分栏同音乐歌词（见padLandscape1020）。
    // 分屏窄窗回退手机1018口径（mainStack闸门）；功能全保留现行真接，文字稿浅色墨字。
    private var padLandscape1019: Bool { Device.windowSize.width > Device.windowSize.height }

    @ViewBuilder private func padStack1019(_ t: MusicTrack?, book: MusicAlbum?, idx: Int, total: Int,
                                           st: (fraction: Double, remaining: Double, done: Int)?,
                                           dur: Double, cover: String?) -> some View {
        // 1020 横屏按用户确认预览：初始整组660居中，点文字稿左右分栏同音乐歌词；
        // 窄regular（分屏宽<760）左右分栏太挤，回退上下版式（竖屏栈，封面按窗高预算收）
        if padLandscape1019 && Device.windowSize.width >= 760 {
            padLandscape1020(t, book: book, idx: idx, total: total, st: st, dur: dur, cover: cover)
        } else {
            padPortrait1019(t, book: book, idx: idx, total: total, st: st, dur: dur, cover: cover)
        }
    }

    @ViewBuilder private func padPortrait1019(_ t: MusicTrack?, book: MusicAlbum?, idx: Int, total: Int,
                                              st: (fraction: Double, remaining: Double, done: Int)?,
                                              dur: Double, cover: String?) -> some View {
        // 一屏预算：非封面固定高约662（含上下边距），短窗封面先收，音量不沉屏外
        let availH1019 = Device.windowSize.height - MusicExpandHost.windowInsets.top - MusicExpandHost.windowInsets.bottom
        let coverSide: CGFloat = min(480, Device.windowSize.width - 266, max(240, availH1019 - 662))
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                topBar1018(t, book: book, pad1019: true)
                if inlineText, let t {
                    inlinePanel(t)
                        .frame(height: 560)
                        .padding(.top, 18)
                        .transition(.opacity)
                    padControls1019(t, book: book, idx: idx, dur: dur)
                } else {
                    listeningRow1019
                        .padding(.top, 16)
                    coverRow1018(t, book: book, idx: idx, total: total, st: st,
                                 cover: cover, pad1019: true, side1019: coverSide)
                        .padding(.top, 20)
                    titleBlock1018(t, book: book, pad1019: true)
                        .padding(.top, 30)
                    Spacer(minLength: 12)
                    padControls1019(t, book: book, idx: idx, dur: dur)
                }
            }
            .padding(.horizontal, 48)
            .padding(.top, inOverlay ? 14 : MusicExpandHost.windowInsets.top + 14)
            .padding(.bottom, inOverlay ? 28 : MusicExpandHost.windowInsets.bottom + 28)
            .frame(minHeight: max(0, Device.windowSize.height
                                  - MusicExpandHost.windowInsets.top
                                  - MusicExpandHost.windowInsets.bottom - 42))
        }
        .onScrollGeometryChange(for: CGFloat.self) { g in
            (g.contentOffset.y + g.contentInsets.top).rounded()
        } action: { _, v in scrollTop1017 = v <= 0 }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(paper1018.ignoresSafeArea())
        .foregroundStyle(ink1018)
        .buttonStyle(.plain)
        .environment(\.colorScheme, .light)
        .contentShape(Rectangle())
        .gesture(collapseDrag, including: inOverlay && !inlineText && scrollTop1017 ? .all : .subviews)
        .animation(.easeInOut(duration: 0.3), value: inlineText)
    }

    // MARK: 1020 iPad横屏有声书播放页（用户确认两张预览）
    // 初始态1194×834：整组宽660居中左右留白对称，封面320左置+右栏72serif/
    // 红点竖线86，书名34，章节行，进度，主控黑圆92，分隔线，底行，音量。
    // 文字稿态同音乐歌词左右分栏：分隔线正中，左半内容宽450封面270居中/
    // 书名30居中/章节行/进度/主控黑圆84/底行/音量，右半当前句30粗体居中
    // 上下句19淡出逐句滚动；再点文字稿钮或封面回居中态。无稿右半空态+生成。
    @ViewBuilder private func padLandscape1020(_ t: MusicTrack?, book: MusicAlbum?, idx: Int, total: Int,
                                               st: (fraction: Double, remaining: Double, done: Int)?,
                                               dur: Double, cover: String?) -> some View {
        let win = Device.windowSize
        Group {
            if inlineText, let t {
                VStack(spacing: 0) {
                    topBar1018(t, book: book, pad1019: true)
                        .padding(.horizontal, 48)
                    HStack(spacing: 0) {
                        landLeft1020(t, book: book, idx: idx, total: total, dur: dur, cover: cover)
                            .frame(width: win.width / 2)
                        Rectangle().fill(gray1018.opacity(0.35)).frame(width: 1)
                        inlinePanel(t, land1020: true)
                            .frame(maxWidth: .infinity, maxHeight: .infinity)
                            .padding(.horizontal, 24)
                            .transition(.opacity)
                    }
                    .frame(maxHeight: .infinity)
                }
                .padding(.top, inOverlay ? 14 : MusicExpandHost.windowInsets.top + 14)
            } else {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) {
                        topBar1018(t, book: book, pad1019: true)
                        listeningRow1019.padding(.top, 10)
                        coverRow1018(t, book: book, idx: idx, total: total, st: st, cover: cover,
                                     pad1019: true,
                                     // 一屏预算：非封面固定高约546，834高封面收至约244，音量一屏内
                                     side1019: min(320, max(200, win.height - MusicExpandHost.windowInsets.top - MusicExpandHost.windowInsets.bottom - 546)),
                                     big1020: 72, rail1020: 86)
                            .padding(.top, 16)
                        titleBlock1018(t, book: book, pad1019: true, size1020: 34)
                            .padding(.top, 22)
                        Spacer(minLength: 6)
                        chapterRow1018(t, book: book, idx: idx, pad1019: true)
                        progress1018(dur: dur, pad1019: true)
                            .padding(.top, 4)
                        statusRow1020
                        mainRow1018(t, book: book, pad1019: true, play1020: 92)
                            .padding(.top, 8)
                        Rectangle().fill(gray1018.opacity(0.35)).frame(height: 1)
                            .padding(.top, 14)
                        bottomRow1018(t, pad1019: true)
                            .padding(.top, 8)
                        volumeRow1020(pad: true)
                            .padding(.top, 4)
                    }
                    .frame(width: min(660, win.width - 96))
                    .frame(maxWidth: .infinity)
                    .padding(.top, inOverlay ? 14 : MusicExpandHost.windowInsets.top + 14)
                    .padding(.bottom, inOverlay ? 18 : MusicExpandHost.windowInsets.bottom + 18)
                    .frame(minHeight: max(0, win.height
                                          - MusicExpandHost.windowInsets.top
                                          - MusicExpandHost.windowInsets.bottom - 32))
                }
                .onScrollGeometryChange(for: CGFloat.self) { g in
                    (g.contentOffset.y + g.contentInsets.top).rounded()
                } action: { _, v in scrollTop1017 = v <= 0 }
            }
        }
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(paper1018.ignoresSafeArea())
        .foregroundStyle(ink1018)
        .buttonStyle(.plain)
        .environment(\.colorScheme, .light)
        .contentShape(Rectangle())
        .gesture(collapseDrag, including: inOverlay && !inlineText && scrollTop1017 ? .all : .subviews)
        .animation(.easeInOut(duration: 0.3), value: inlineText)
    }

    /// 1020 文字稿态左半：全部播放功能（内容宽450，封面270居中）
    @ViewBuilder private func landLeft1020(_ t: MusicTrack?, book: MusicAlbum?, idx: Int,
                                           total: Int, dur: Double, cover: String?) -> some View {
        let win = Device.windowSize
        ScrollView(showsIndicators: false) {
            VStack(spacing: 0) {
                coverOnly1020(t, cover: cover,
                              // 一屏预算：左半非封面固定高约451（含顶栏），短窗封面先收
                              side: min(270, max(176, win.height - MusicExpandHost.windowInsets.top - MusicExpandHost.windowInsets.bottom - 451)))
                titleBlock1018(t, book: book, size1020: 30, center1020: true,
                               sub1020: "\(book?.artist ?? t?.artist ?? "") · 第 \(idx + 1) 章 / 共 \(total) 章")
                    .padding(.top, 18)
                Spacer(minLength: 8)
                chapterRow1018(t, book: book, idx: idx)
                progress1018(dur: dur, hideCenter1020: true)
                    .padding(.top, 2)
                statusRow1020
                mainRow1018(t, book: book, play1020: 84, red1020: true)
                    .padding(.top, 6)
                Rectangle().fill(gray1018.opacity(0.35)).frame(height: 1)
                    .padding(.top, 12)
                bottomRow1018(t)
                    .padding(.top, 8)
                volumeRow1020(pad: false)
                    .padding(.top, 4)
            }
            .frame(width: min(450, win.width / 2 - 64))
            .frame(maxWidth: .infinity)
            .padding(.bottom, inOverlay ? 18 : MusicExpandHost.windowInsets.bottom + 18)
            .frame(minHeight: max(0, win.height
                                  - MusicExpandHost.windowInsets.top
                                  - MusicExpandHost.windowInsets.bottom - 76))
        }
    }

    /// 1020 分栏左封面（居中，点按回居中态，横滑换章同coverRow1018）
    @ViewBuilder private func coverOnly1020(_ t: MusicTrack?, cover: String?, side: CGFloat) -> some View {
        ZStack {
            MusicCoverFill(cover: cover, hiRes: true)
                .frame(width: side, height: side)
                .clipped()
        }
        .clipShape(RoundedRectangle(cornerRadius: 6, style: .continuous))
        .shadow(color: Color.black.opacity(0.2), radius: 14, y: 8)
        .opacity(coverHidden ? 0 : 1)
        .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { ex.reportCover($0) }
        .contentShape(Rectangle())
        .onTapGesture { flip(false) }
        .gesture(coverDrag1017, including: inOverlay ? .all : .subviews)
        .accessibilityElement(children: .ignore)
        .accessibilityLabel("书封面")
        .accessibilityHint("点按收起文字稿")
        .accessibilityAddTraits(.isButton)
        .accessibilityAction { flip(false) }
    }

    @ViewBuilder private var statusRow1020: some View {
        if let e = player.error {
            Text(e).font(.system(size: 13)).foregroundStyle(Color.red).lineLimit(2)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
        } else if let m = statusNote {
            Text(m).font(.system(size: 13)).foregroundStyle(gray1018).lineLimit(1)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 4)
        }
    }

    private func volumeRow1020(pad: Bool) -> some View {
        HStack(spacing: 14) {
            Image(systemName: "speaker.fill").font(.system(size: pad ? 16 : 13)).foregroundStyle(gray1018)
            M3VolumeBar(round1017: true)
            Image(systemName: "speaker.wave.3.fill").font(.system(size: pad ? 16 : 13)).foregroundStyle(gray1018)
        }
    }

    private var listeningRow1019: some View {
        HStack(spacing: 10) {
            Text("正在收听").font(.system(size: 16)).tracking(2).foregroundStyle(gray1018)
            Rectangle().fill(gray1018.opacity(0.35)).frame(height: 1)
        }
    }

    /// iPad竖屏控件列：章节行→进度→状态→主控→分隔线→底行→音量
    @ViewBuilder private func padControls1019(_ t: MusicTrack?, book: MusicAlbum?, idx: Int, dur: Double) -> some View {
        VStack(spacing: 0) {
            chapterRow1018(t, book: book, idx: idx, pad1019: true)
                .padding(.top, 20)
            progress1018(dur: dur, pad1019: true)
                .padding(.top, 10)
            if let e = player.error {
                Text(e).font(.system(size: 15)).foregroundStyle(Color.red).lineLimit(2)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
            } else if let m = statusNote {
                Text(m).font(.system(size: 15)).foregroundStyle(gray1018).lineLimit(1)
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.top, 6)
            }
            Spacer(minLength: 10)
            mainRow1018(t, book: book, pad1019: true)
                .padding(.top, 18)
            Rectangle().fill(gray1018.opacity(0.35)).frame(height: 1)
                .padding(.top, 28)
            bottomRow1018(t, pad1019: true)
                .padding(.top, 14)
            HStack(spacing: 14) {
                Image(systemName: "speaker.fill").font(.system(size: 16)).foregroundStyle(gray1018)
                M3VolumeBar(round1017: true)
                Image(systemName: "speaker.wave.3.fill").font(.system(size: 16)).foregroundStyle(gray1018)
            }
            .padding(.top, 10)
        }
    }

    @ViewBuilder private func topBar1018(_ t: MusicTrack?, book: MusicAlbum?, pad1019: Bool = false) -> some View {
        HStack(spacing: pad1019 ? 36 : 28) {
            Button { if inOverlay { ex.collapse() } else { dismiss() } } label: {
                Image(systemName: "chevron.down").font(.system(size: pad1019 ? 24 : 20, weight: .medium))
                    .frame(width: 44, height: 44, alignment: .leading).contentShape(Rectangle())
            }
            .accessibilityLabel("收起播放页")
            Spacer()
            RoutePickerButton(tint: UIColor(red: 0.35, green: 0.34, blue: 0.32, alpha: 1))
                .frame(width: pad1019 ? 32 : 27, height: pad1019 ? 32 : 27)
                .accessibilityLabel("输出设备").hit44(8)
            if let book {
                let fav = !book.tracks.isEmpty && book.tracks.allSatisfy { user.isFavorite($0.id) }
                Button {
                    for x in book.tracks where user.isFavorite(x.id) == fav { user.toggleFavorite(x.id) }
                } label: {
                    Image(systemName: fav ? "heart.fill" : "heart")
                        .font(.system(size: pad1019 ? 28 : 24, weight: .regular))
                        .foregroundStyle(fav ? Color.red.opacity(0.8) : ink1018)
                        .frame(width: 32, height: 44).contentShape(Rectangle())
                }
                .accessibilityLabel(fav ? "取消收藏" : "收藏")
            }
            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    showMore555 = true; playerExpand555 = nil
                }
            } label: {
                Image(systemName: "ellipsis").font(.system(size: pad1019 ? 24 : 20, weight: .semibold))
                    .frame(width: 32, height: 44, alignment: .trailing).contentShape(Rectangle())
            }
            .accessibilityLabel("更多")
        }
        .foregroundStyle(ink1018)
    }

    @ViewBuilder private func coverRow1018(_ t: MusicTrack?, book: MusicAlbum?, idx: Int, total: Int,
                                           st: (fraction: Double, remaining: Double, done: Int)?,
                                           cover: String?, pad1019: Bool = false,
                                           side1019: CGFloat? = nil,
                                           big1020: CGFloat? = nil,
                                           rail1020: CGFloat? = nil) -> some View {
        // 手机一屏预算：非封面固定高约656，封面按窗高收（393宽短窗收至下限172，
        // 440×956收至约207），音量尽量一屏内、不沉屏外靠滚
        let availH1018 = Device.windowSize.height - MusicExpandHost.windowInsets.top - MusicExpandHost.windowInsets.bottom
        let coverSide = side1019 ?? min(Device.windowSize.width * 0.58, 340, max(172, availH1018 - 656))
        HStack(alignment: .top, spacing: 20) {
            ZStack {
                MusicCoverFill(cover: cover, hiRes: true)
                    .frame(width: coverSide, height: coverSide)
                    .clipped()
            }
            .clipShape(RoundedRectangle(cornerRadius: pad1019 ? 6 : 4, style: .continuous))
            .shadow(color: Color.black.opacity(0.2), radius: 14, y: 8)
            .opacity(coverHidden ? 0 : 1)
            .onGeometryChange(for: CGRect.self) { $0.frame(in: .global) } action: { ex.reportCover($0) }
            .contentShape(Rectangle())
            .onTapGesture { if t != nil { flip(true) } }
            .gesture(coverDrag1017, including: inOverlay ? .all : .subviews)
            .accessibilityElement(children: .ignore)
            .accessibilityLabel("书封面")
            .accessibilityHint("点按显示文字稿")
            .accessibilityAddTraits(.isButton)
            .accessibilityAction { if t != nil { flip(true) } }
            VStack(alignment: .leading, spacing: 0) {
                Text("当前章节").font(.system(size: pad1019 ? 16 : 13)).tracking(1).foregroundStyle(gray1018)
                    .padding(.top, 10)
                Text("\(idx + 1)").font(.system(size: big1020 ?? (pad1019 ? 96 : 64), weight: .regular, design: .serif))
                    .monospacedDigit().lineLimit(1).minimumScaleFactor(0.6)
                Text("/ \(total)").font(.system(size: pad1019 ? 20 : 16)).foregroundStyle(gray1018).monospacedDigit()
                MusicClockView { e in
                    let live: (fraction: Double, remaining: Double)? = book.map {
                        BookStats.live($0, idx: idx, elapsed: scrub ?? e, chapterDuration: player.duration)
                    }
                    let f: Double = min(max(live?.fraction ?? st?.fraction ?? 0, 0), 1)
                    let remain: Double = live?.remaining ?? st?.remaining ?? 0
                    VStack(alignment: .leading, spacing: 10) {
                        ZStack(alignment: .topLeading) {
                            Rectangle().fill(gray1018.opacity(0.4)).frame(width: 1, height: rail1020 ?? (pad1019 ? 140 : 56))
                                .padding(.leading, 4)
                            Circle().fill(Color.red.opacity(0.75)).frame(width: pad1019 ? 9 : 7, height: pad1019 ? 9 : 7)
                                .offset(y: ((rail1020 ?? (pad1019 ? 140 : 56)) - (pad1019 ? 9 : 7)) * f)
                        }
                        .frame(height: rail1020 ?? (pad1019 ? 140 : 56))
                        Text("全书 \(BookStats.percentText(f))")
                            .font(.system(size: pad1019 ? 17 : 14)).foregroundStyle(gray1018).lineLimit(1)
                        if remain > 0 {
                            Text("剩约 \(BookStats.hours(remain))")
                                .font(.system(size: pad1019 ? 17 : 14)).foregroundStyle(gray1018)
                                .lineLimit(2).minimumScaleFactor(0.8)
                        }
                    }
                }
                .padding(.top, pad1019 ? 30 : 22)
            }
            Spacer(minLength: 0)
        }
    }

    @ViewBuilder private func titleBlock1018(_ t: MusicTrack?, book: MusicAlbum?, pad1019: Bool = false,
                                             size1020: CGFloat? = nil, center1020: Bool = false,
                                             sub1020: String? = nil) -> some View {
        VStack(alignment: center1020 ? .center : .leading, spacing: 0) {
            Text((book?.title ?? t?.album ?? "").displayBookTitle664)
                .font(.system(size: size1020 ?? (pad1019 ? 40 : 32), weight: .medium)).tracking(2)
                .lineLimit(2).minimumScaleFactor(0.7)
                .multilineTextAlignment(center1020 ? .center : .leading)
                .frame(maxWidth: .infinity, alignment: center1020 ? .center : .leading)
            if let sub1020 {
                Text(sub1020).font(.system(size: 15)).foregroundStyle(gray1018).lineLimit(1)
                    .padding(.top, 8)
            } else if let a = book?.artist, !a.isEmpty, a != "未知歌手" {
                Text(a).font(.system(size: pad1019 ? 19 : 16)).foregroundStyle(gray1018).lineLimit(1)
                    .padding(.top, 14)
            }
            if sub1020 == nil, let c = t?.artist, !c.isEmpty, c != book?.artist {
                Text(c).font(.system(size: pad1019 ? 18 : 15)).foregroundStyle(gray1018).lineLimit(1)
                    .padding(.top, 6)
            }
        }
    }

    @ViewBuilder private func chapterRow1018(_ t: MusicTrack?, book: MusicAlbum?, idx: Int, pad1019: Bool = false) -> some View {
        HStack(spacing: 14) {
            Text("\(idx + 1)").font(.system(size: pad1019 ? 24 : 20, weight: .semibold)).monospacedDigit()
            Rectangle().fill(gray1018.opacity(0.5)).frame(width: 1, height: 20)
            Text(EpisodeTitle665(raw: t?.title ?? "", bookTitle: book?.title ?? t?.album ?? "").name)
                .font(.system(size: pad1019 ? 24 : 20, weight: .medium)).lineLimit(1)
            Spacer(minLength: 8)
            Button { player.previous() } label: {
                Image(systemName: "backward.end.fill").font(.system(size: pad1019 ? 20 : 17))
                    .frame(width: 44, height: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("上一章")
            Button { player.next() } label: {
                Image(systemName: "forward.end.fill").font(.system(size: pad1019 ? 20 : 17))
                    .frame(width: 44, height: 44, alignment: .trailing).contentShape(Rectangle())
            }
            .accessibilityLabel("下一章")
        }
        .foregroundStyle(ink1018)
    }

    @ViewBuilder private func progress1018(dur: Double, pad1019: Bool = false, hideCenter1020: Bool = false) -> some View {
        VStack(spacing: 0) {
            MusicClockView { e in
                RoundSlider1017(fraction: min(max((scrub ?? e) / max(dur, 1), 0), 1),
                                enabled: player.duration > 0,
                                onScrub: { f in scrub = min(f * dur, max(0, player.duration - 1.5)) },
                                onCommit: { if let s = scrub { player.seek(s); scrub = nil } })
                .accessibilityLabel("本章进度")
                .accessibilityValue(Text(player.duration > 0
                    ? "已播 \(MusicTime.text(scrub ?? e))，共 \(MusicTime.text(player.duration))"
                    : "时长未知"))
            }
            MusicClockView { e in
                let cur = scrub ?? e
                HStack {
                    Text(MusicTime.text(cur)).fixedSize().layoutPriority(1)
                    Spacer(minLength: 6)
                    if !hideCenter1020 {
                    Text(player.duration > 0
                         ? "本章还剩约 \(max(0, Int(((player.duration - cur) / Double(max(player.bookRate, 0.1)) / 60).rounded()))) 分钟"
                         : "时长未知，进度不可拖动")
                        .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    Spacer(minLength: 6)
                    Text(player.duration > 0 ? "-" + MusicTime.text(max(0, player.duration - cur)) : "--:--")
                        .fixedSize().layoutPriority(1)
                }
                .font(.system(size: pad1019 ? 16 : 14).monospacedDigit())
                .foregroundStyle(gray1018)
            }
        }
    }

    @ViewBuilder private func mainRow1018(_ t: MusicTrack?, book: MusicAlbum?, pad1019: Bool = false, play1020: CGFloat? = nil, red1020: Bool = false) -> some View {
        HStack(spacing: 0) {
            Button { flip(!inlineText) } label: {
                Image(systemName: "text.bubble").font(.system(size: pad1019 ? 30 : 25, weight: .light))
                    .foregroundStyle(inlineText ? (red1020 ? Color.red.opacity(0.8) : Color(red: 0.42, green: 0.35, blue: 0.80)) : gray1018)
                    .frame(maxWidth: .infinity, minHeight: 56).contentShape(Rectangle())
            }
            .disabled(t == nil)
            .accessibilityLabel(inlineText ? "收起文字稿" : "文字稿")
            Button { player.seek(max(0, player.elapsed - 15)) } label: {
                Image(systemName: "gobackward.15").font(.system(size: pad1019 ? 37 : 31, weight: .light))
                    .frame(maxWidth: .infinity, minHeight: 56).contentShape(Rectangle())
            }
            .accessibilityLabel("后退15秒")
            Button { player.toggle() } label: {
                ZStack {
                    if player.loading || player.buffering973 {   // 载入/缓冲只播放键一处转圈，封面不再重复
                        ProgressView().controlSize(.small).tint(Color.white)
                    } else {
                        Image(systemName: player.playing ? "pause.fill" : "play.fill")
                            .font(.system(size: play1020.map { $0 * 0.38 } ?? (pad1019 ? 38 : 32), weight: .semibold)).foregroundStyle(Color.white)
                    }
                }
                .frame(width: play1020 ?? (pad1019 ? 100 : 84), height: play1020 ?? (pad1019 ? 100 : 84))
                .background(Circle().fill(ink1018))
                .contentShape(Circle())
            }
            .frame(maxWidth: .infinity)
            .accessibilityLabel(player.loading || player.buffering973 ? "正在缓冲" : (player.playing ? "暂停" : "播放"))
            Button { player.seek(min(player.duration, player.elapsed + 30)) } label: {
                Image(systemName: "goforward.30").font(.system(size: pad1019 ? 37 : 31, weight: .light))
                    .frame(maxWidth: .infinity, minHeight: 56).contentShape(Rectangle())
            }
            .accessibilityLabel("前进30秒")
            Button {
                if book?.tracks.isEmpty != false {
                    markNote = "这本书还没有章节"
                    MusicToast851.shared.show("这本书还没有章节")
                } else {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { showToc = true }
                }
            } label: {
                Image(systemName: "list.bullet").font(.system(size: pad1019 ? 27 : 22, weight: .light))
                    .foregroundStyle(gray1018)
                    .frame(maxWidth: .infinity, minHeight: 56).contentShape(Rectangle())
            }
            .accessibilityLabel("目录")
        }
        .foregroundStyle(ink1018)
    }

    @ViewBuilder private func bottomRow1018(_ t: MusicTrack?, pad1019: Bool = false) -> some View {
        HStack(spacing: 0) {
            LockedMenu {
                Picker("语速", selection: Binding(
                    get: { player.bookRate },
                    set: { player.setBookRate($0) })) {
                    ForEach([3, 2.5, 2, 1.75, 1.5, 1.25, 1, 0.75] as [Float], id: \.self) { r in
                        Text("\(String(format: "%g", Double(r))) 倍").tag(r)
                    }
                }
            } label: {
                HStack(spacing: 8) {
                    Text(player.bookRate == 1 ? "1×" : String(format: "%g×", Double(player.bookRate)))
                        .font(.system(size: pad1019 ? 19 : 16, weight: .semibold)).foregroundStyle(ink1018)
                    Text("语速").font(.system(size: pad1019 ? 19 : 15)).foregroundStyle(gray1018)
                }
                .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel("语速")
            Button {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { showSleep555 = true }
            } label: {
                HStack(spacing: 8) {
                    Image(systemName: "moon.zzz").font(.system(size: pad1019 ? 20 : 17, weight: .light))
                    Text(sleepText).font(.system(size: pad1019 ? 19 : 15))
                }
                .foregroundStyle(gray1018)
                .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }
            .accessibilityLabel(sleepText == "定时" ? "睡眠定时" : sleepText)
            Button { if let t { addBookmark667(t) } } label: {
                HStack(spacing: 8) {
                    Image(systemName: "bookmark").font(.system(size: pad1019 ? 20 : 17, weight: .light))
                    Text("书签").font(.system(size: pad1019 ? 19 : 15))
                }
                .foregroundStyle(gray1018)
                .frame(maxWidth: .infinity, minHeight: 44).contentShape(Rectangle())
            }
            .disabled(t == nil)
            .accessibilityLabel("书签")
        }
    }

    private func addBookmark667(_ t: MusicTrack) {
        let sec = player.elapsed
        toastDup851 = !prefs.addMark(t.id, sec)   // 851 重复添加不再假报已添加
        withAnimation(.easeInOut(duration: 0.25)) {
            toastTrack667 = t.id
            toastSec667 = sec
        }
        Task { @MainActor in
            try? await Task.sleep(for: .seconds(3))
            if toastTrack667 == t.id, toastSec667 == sec {
                withAnimation(.easeInOut(duration: 0.25)) { toastTrack667 = nil }
            }
        }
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

    /// 1017 封面横滑上一章/下一章（与上一章/下一章钮并存），竖拖收起同 collapseDrag
    private var coverDrag1017: some Gesture {
        DragGesture(minimumDistance: 12, coordinateSpace: .global)
            .onChanged { v in
                // 竖拖收起只在滚动偏移0时接（同collapseDrag），横滑换章不受影响
                if abs(v.translation.height) >= abs(v.translation.width), inOverlay, scrollTop1017 {
                    ex.dragChanged(v.translation)
                }
            }
            .onEnded { v in
                if abs(v.translation.width) > abs(v.translation.height) {
                    if v.translation.width < -60 { player.next() }
                    else if v.translation.width > 60 { player.previous() }
                } else if inOverlay, scrollTop1017 {
                    ex.dragEnded(v)
                }
            }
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
    @ViewBuilder private func inlinePanel(_ t: MusicTrack, land1020: Bool = false,
                                          dark1058: Bool = false) -> some View {
        // 1019 iPad文字稿浅色墨字；1058 手机400版深底白字（dark1058，iPad默认false不变）
        let fg1018: Color = dark1058 ? Color.white : ink1018
        let sub1018: Color = dark1058 ? Color.white.opacity(0.65) : gray1018
        let mine = job.trackId == t.id
        let lines = mine && !job.lines.isEmpty ? job.lines : savedLines
        if mine && job.running && lines.isEmpty {
            VStack(spacing: 10) {
                Spacer(minLength: 0)
                Image(systemName: "waveform").font(.system(size: 26)).foregroundStyle(sub1018)
                Text("正在生成文字稿").font(.system(size: 20, weight: .semibold))
                Text(job.progressText).font(.system(size: 13)).monospacedDigit().foregroundStyle(sub1018)
                ProgressView(value: job.progress).tint(fg1018).frame(maxWidth: 200)
                Text("生成好就显示在这里。生成时请让 Hark 影音留在前台。").font(.system(size: 12)).foregroundStyle(sub1018)
                    .multilineTextAlignment(.center)
                HStack(spacing: 12) {
                    Button("查看详情") { showTranscript = true }
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(dark1058 ? Color.black : Color.white)
                        .padding(.horizontal, 16).frame(height: 38)
                        .background(Capsule().fill(dark1058 ? Color.white : ink1018))
                    Button("停止") { job.cancel() }
                        .font(.system(size: 14, weight: .semibold)).foregroundStyle(fg1018)
                        .padding(.horizontal, 16).frame(height: 38)
                        .background(Capsule().fill(dark1058 ? Color.white.opacity(0.12)
                                                           : Color.black.opacity(0.08)))
                }
                .padding(.top, 4)
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity)
        } else if lines.isEmpty, let notes = podcastNotes(t) {
            // 1.23.267 播客：没有文字稿时显示这一集的 shownotes（有时间戳章节就列出来，点了跳过去）；原来的「生成文字稿」放在最后
            PodcastNotesView(text: notes, trackId: t.id,
                             status: mine && !job.status.isEmpty && !job.running ? job.status : nil,
                             otherRunning: job.running && !mine, dark1058: dark1058) { job.start(t) }
        } else if lines.isEmpty {
            // 无稿空态：左对齐提示 + 墨胶囊生成入口（状态/另一章提示保留）
            VStack(alignment: .leading, spacing: 14) {
                Spacer(minLength: 0)
                Text("这一章还没有文字稿")
                    .font(.system(size: 24, weight: .heavy)).foregroundStyle(fg1018)
                Text("生成后会像歌词一样跟着播放滚动")
                    .font(.system(size: 14)).foregroundStyle(sub1018)
                if mine, !job.status.isEmpty, !job.running { Text(job.status).font(.system(size: 12)).foregroundStyle(dark1058 ? Color(red: 1, green: 0.65, blue: 0.35) : Color(red: 0.70, green: 0.30, blue: 0)) }   // 深橙纸底/浅橙深底，均保对比
                Button { job.start(t) } label: {
                    Label("生成文字稿", systemImage: "waveform")
                        .font(.system(size: 15, weight: .bold))
                        .foregroundStyle(dark1058 ? Color.black : Color.white)
                        .padding(.horizontal, 18).frame(height: 40)
                        .background(Capsule().fill(dark1058 ? Color.white : ink1018))
                }
                .disabled(job.running)
                .opacity(job.running ? 0.5 : 1)
                if job.running, !mine { Text("另一章正在生成，等它完成").font(.system(size: 12)).foregroundStyle(sub1018) }
                Spacer(minLength: 0)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .leading)
            .padding(.horizontal, 24)
        } else {
            TranscriptFollowView(lines: lines, trackId: t.id,
                                 note: mine && job.running ? "还在识别 \(Int(job.progress * 100))%，后面的内容稍后出现" : nil,
                                 center1020: land1020, dark1058: dark1058)
            // 1019 手机/iPad浅色文字稿墨字
        }
    }


    private var sleepText: String {
        if player.sleepChapterEnd { return "本章完" }
        if let d = player.sleepAt { return "\(max(1, Int(d.timeIntervalSinceNow / 60) + 1)) 分" }
        return "定时"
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

    // MARK: 667 播放页三点菜单（定高330、中性深底、去重复快捷键）
    // 睡眠/语速/书签/收藏已在工具栏与顶栏，三点只留前往/信息/跳过/标签。
    @ViewBuilder private func playerSheet555(_ t: MusicTrack?, book: MusicAlbum?,
                                             idx: Int, total: Int) -> some View {
        let remainMin = max(0, Int((player.duration - player.elapsed)
                                   / Double(max(player.bookRate, 0.1)) / 60))
        ScrollView(showsIndicators: false) {
            VStack(alignment: .leading, spacing: 10) {
                HStack(spacing: 12) {
                    MusicCover(cover: t?.cover ?? book?.cover, size: 48, corner: 10)
                    VStack(alignment: .leading, spacing: 2) {
                        Text(t.map { EpisodeTitle665(raw: $0.title, bookTitle: book?.title ?? $0.album).name }
                             ?? book?.title.displayBookTitle664 ?? "有声书")
                            .font(.system(size: 15, weight: .bold)).foregroundStyle(Color.white)
                            .lineLimit(1)
                        Text("\((book?.title ?? t?.album ?? "").displayBookTitle664) · 第 \(idx + 1) / \(total) 集 · 本集剩余 \(remainMin) 分钟")
                            .font(.system(size: 12)).foregroundStyle(Color.white.opacity(0.5))
                            .lineLimit(1).minimumScaleFactor(0.7)
                    }
                    Spacer(minLength: 0)
                }
                .padding(.top, 20)
                if let book {
                    let p = prefs.get(book.id)
                    Group14_667 {
                        SheetRow667(icon: "book", title: "前往这本书") {
                            runMore555 { goto = MusicGoto(route: .book(book.id)) }
                        }
                        SheetSep667()
                        SheetRow667(icon: "info.circle", title: "这本书信息") {
                            runMore555 { showInfo = true }
                        }
                    }
                    Group14_667 {
                        SheetRow667(icon: "forward.end", title: "跳过片头片尾",
                                    trailing: (prefs.intro(for: book.id) == 0 && prefs.outro(for: book.id) == 0) ? "关" : "开",
                                    chevron: true) {
                            togglePlayerExpand555("skip")
                        }
                        if playerExpand555 == "skip" { playerSkipRows555(book, p) }
                        SheetSep667()
                        SheetRow667(icon: "tag", title: "标签与封面", chevron: true) {
                            togglePlayerExpand555("meta")
                        }
                        if playerExpand555 == "meta" {
                            MusicSheetSubRow552(title: "编辑标签", icon: "pencil") {
                                runMore555 { edit = book }
                            }
                            MusicSheetSubRow552(title: "重新读取标签", icon: "tag") {
                                runMore555 {
                                    markNote = nil
                                    readTagsToast933(book.tracks, title: "《\(book.title)》")
                                }
                            }
                            MusicSheetSubRow552(title: "更换图片（相册）", icon: "photo") {
                                runMore555 { pickPhoto555 = true }
                            }
                        }
                    }
                }
            }
        }
    }

    @ViewBuilder private func playerSkipRows555(_ book: MusicAlbum, _ p: BookPrefs.Book) -> some View {
        // 851 0=跟随全局、-1=明确不跳过，两者分开选，显示与实际一致
        let skips: [Double] = [0, -1, 5, 10, 15, 20, 30, 45, 60, 90, 120]
        Text("跳过片头").font(.system(size: 13))
            .foregroundStyle(Color.white.opacity(0.55))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 54).padding(.top, 8)
        ForEach(skips, id: \.self) { v in
            MusicSheetSubRow552(title: BookPrefs.skipTitle851(v, global: BookPrefs.defaultIntro),
                                icon: p.intro == v ? "checkmark" : "forward.end") {
                prefs.update(book.id) { $0.intro = v }
            }
        }
        Text("跳过片尾").font(.system(size: 13))
            .foregroundStyle(Color.white.opacity(0.55))
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.leading, 54).padding(.top, 8)
        ForEach(skips, id: \.self) { v in
            MusicSheetSubRow552(title: BookPrefs.skipTitle851(v, global: BookPrefs.defaultOutro),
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

    private var gen933 = 0
    func cancel() { gen933 += 1; task?.cancel(); task = nil; running = false; status = "已停止" }

    func start(_ t: MusicTrack) {
        guard task == nil else {
            // 933 忙时明说（原静默返回像假钮）
            MusicToast851.shared.show("另一章文字稿正在生成，等它完成或先停止")
            return
        }
        gen933 += 1
        let gen = gen933
        trackId = t.id
        lines = []
        progress = 0
        status = "准备中"
        running = true
        MusicToast851.shared.show("开始生成文字稿「\(t.title)」，可离开本页，进度在底部胶囊", seconds: 3.5)
        task = Task { [weak self] in
            await self?.run(t)
            guard let self, self.gen933 == gen else { return }   // 933 旧任务收尾不许清掉新任务状态
            self.task = nil
            self.running = false
            // 933 离页也能收到结果（原只有弹窗里的 status，离开就无声无息）
            if !Task.isCancelled {
                MusicToast851.shared.show("文字稿「\(t.title)」：\(self.status)", seconds: 5)
            }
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
            }.glassRows() }.audiobookSheetGlass1001()   // 1001 去海军蓝底，统一 glass787 深玻璃（同 788 菜单）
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
        .dynamicTypeSize(.large)   // 791 字号锁定
    }
}


// MARK: - 1.23.24 音乐 ⇄ 有声书 标记、单集编辑标签

/// 旧的 books.json 没有 asBook 等字段：缺了就用默认值，不能整份读失败
extension BookPrefs.Book {
    private enum K: String, CodingKey { case intro, outro, pinned, archived, hidden, asMusic, asBook, keepOffline933 }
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
        keepOffline933 = try c.decodeIfPresent(Bool.self, forKey: .keepOffline933) ?? false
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
                    TextField("标题", text: $title).tint(.textSelection833)
                    TextField("演播", text: $narrator).tint(.textSelection833)
                } header: { Text(track.file.name) } footer: { Text("只改 App 里的信息，不改网盘上的文件。改过之后重新扫描、读标签都不会覆盖。") }
            }.glassRows() }.audiobookSheetGlass1001()   // 1001 去海军蓝底，统一 glass787 深玻璃（同 788 菜单）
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
        .dynamicTypeSize(.large)   // 791 字号锁定
    }
}


// MARK: - 1.23.28 文字稿逐句跟随（像歌词：说到哪句亮哪句）
/// 只有这个视图观察播放进度，外面带菜单的页面不跟着重绘
struct TranscriptFollowView: View {
    var lines: [TranscriptJob.Line]
    var trackId: String
    var note: String? = nil
    var center1020 = false   // 1020 iPad横屏分栏：当前句30粗体居中、上下句19淡出
    var dark1058 = false   // 1058 手机400版深底白字（默认墨字，iPad不变）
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
        let base: Color = dark1058 ? Color.white : Color(red: 0.12, green: 0.12, blue: 0.12)   // 1019浅色墨字/1058深底白字
        ScrollViewReader { proxy in
            ScrollView {
                LazyVStack(alignment: center1020 ? .center : .leading, spacing: center1020 ? 26 : 14) {
                    if let note { Text(note).font(.caption).foregroundStyle(base.opacity(0.6)) }
                    ForEach(Array(lines.enumerated()), id: \.offset) { i, l in
                        let on = i == cur
                        Button { if playing { MusicPlayer.shared.seek(l.at) } } label: {
                            Text(l.text)
                                .font(.system(size: center1020 ? (on ? 30 : 19) : (on ? 23 : 20),
                                              weight: on ? .bold : .semibold))
                                .foregroundStyle(on ? base : base.opacity(
                                    center1020
                                        ? (cur.map { max(0.16, 0.5 - 0.16 * Double(abs(i - $0))) } ?? 0.6)
                                        : (cur == nil ? 0.75 : 0.35)))
                                .multilineTextAlignment(center1020 ? .center : .leading)
                                .frame(maxWidth: .infinity,
                                       alignment: center1020 ? .center : .topLeading)
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .id(i)
                        .animation(.easeInOut(duration: 0.25), value: on)
                    }
                }
                .padding(.vertical, center1020 ? 300 : 40)
                .padding(.horizontal, center1020 ? 48 : 0)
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

/// 说到哪一章亮哪一章，点一章跳过去；下面是全文。原来空文稿页的「生成文字稿」放在最后（同一个功能，没加新按钮）
struct PodcastNotesView: View {
    var text: String
    var trackId: String
    var status: String? = nil
    var otherRunning = false
    var dark1058 = false   // 1058 手机400版深底白字（默认墨字，iPad不变）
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
                    Text("章节").font(.footnote).tracking(1).foregroundStyle(dark1058 ? Color.white.opacity(0.6) : Color(red: 0.45, green: 0.44, blue: 0.42))
                    ForEach(Array(chs.enumerated()), id: \.offset) { i, c in
                        let on = i == cur
                        Button { if playing { MusicPlayer.shared.seek(c.at) } } label: {
                            HStack(alignment: .firstTextBaseline, spacing: 12) {
                                Text(MusicTime.text(c.at)).font(.subheadline).monospacedDigit()
                                    .foregroundStyle((dark1058 ? Color.white : Color(red: 0.12, green: 0.12, blue: 0.12)).opacity(on ? 0.9 : 0.5))
                                    .frame(minWidth: 52, alignment: .leading)
                                Text(c.text).font(.system(size: on ? 19 : 17, weight: on ? .bold : .semibold))
                                    .foregroundStyle((dark1058 ? Color.white : Color(red: 0.12, green: 0.12, blue: 0.12)).opacity(on ? 1 : (cur == nil ? 0.8 : 0.45)))
                                    .multilineTextAlignment(.leading)
                                    .frame(maxWidth: .infinity, alignment: .leading)
                            }
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        .animation(.easeOut(duration: 0.25), value: on)
                    }
                    Rectangle().fill(dark1058 ? Color.white.opacity(0.2) : Color.black.opacity(0.15)).frame(height: 1).padding(.vertical, 6)
                }
                Text("节目简介").font(.footnote).tracking(1).foregroundStyle(dark1058 ? Color.white.opacity(0.6) : Color(red: 0.45, green: 0.44, blue: 0.42))
                Text(text).font(.body).foregroundStyle((dark1058 ? Color.white : Color(red: 0.12, green: 0.12, blue: 0.12)).opacity(0.85))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .fixedSize(horizontal: false, vertical: true)
                    .textSelection(.enabled)
                VStack(spacing: 8) {
                    if let status { Text(status).font(.caption).foregroundStyle(dark1058 ? Color(red: 1, green: 0.65, blue: 0.35) : Color.orange).multilineTextAlignment(.center) }
                    Button(action: generate) { Label("生成文字稿", systemImage: "waveform.and.mic").font(.footnote.weight(.medium)) }
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background(Capsule().fill(dark1058 ? Color.white.opacity(0.12) : Color.clear))
                        .overlay(Capsule().stroke(dark1058 ? Color.white.opacity(0.18) : Color.clear, lineWidth: 0.5))
                        .modifier(PodcastGenGlass1058(dark1058: dark1058))
                        .disabled(job.running)
                    if otherRunning { Text("另一章正在生成，等它完成").font(.caption).foregroundStyle(dark1058 ? Color.white.opacity(0.6) : Color(red: 0.45, green: 0.44, blue: 0.42)) }
                }
                .frame(maxWidth: .infinity)
                .padding(.top, 10)
            }
            .padding(.vertical, 12)
        }
        .scrollIndicators(.hidden)
    }
}

/// 1058 播客稿「生成文字稿」钮：iPad/浅色保留原 musicGlassCapsule，手机400版深底平面（底已在调用处画）
struct PodcastGenGlass1058: ViewModifier {
    var dark1058: Bool
    func body(content: Content) -> some View {
        if dark1058 { content } else { content.musicGlassCapsule() }
    }
}

// MARK: - 1.23.560 有声书搜索页（用户代码包 8/9；1001 深紫清理，底同主页封面色）
// 下方菜单搜索（有声书通道时）只显示有声书内容：搜书名 / 作者 / 章节（支持拼音），
// 不显示音乐 / 电台 / 播客等其他分类。空搜：最近搜索（真历史）/ 快速筛选
// （在听 / 未开始 / 已听完 / 收藏 + 共 N 本）/ 推荐看看（真实书、换一批轮换）；
// 有词：全部 / 书名 / 作者 / 章节胶囊 + 书名 / 作者 / 章节分组组卡，命中词浅蓝灰高亮，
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
    /// 1001 高亮 / 选中胶囊：主页同款浅蓝灰 accent（原浅紫 #c9a7f5 清理）
    private static let accent560 = AudiobookTheme.accent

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
            .tapBlankDismissKeyboard801()   // 801 点空白收键盘
        }
        .dynamicTypeSize(.large)   // 1001 字号锁定，不跟系统文字大小变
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

    /// 1001 底同主页口径：AudiobookHomeBackdrop 继续收听封面色
    /// （AudiobookTint.key 由主页喂；无封面时同主页黑渐变兜底），
    /// 原深紫渐变 + 紫辉光清理。玻璃仍在内容后。
    /// 顶部加深暗罩：白/浅封面时标题与搜索栏白字保对比（主页 hero 有
    /// 自己的遮罩，搜索页原直铺封面色，浅封面白字发飘），下半渐隐不压内容
    private var backdrop560: some View {
        ZStack {
            AudiobookHomeBackdrop()
            LinearGradient(stops: [.init(color: .black.opacity(0.62), location: 0),
                                   .init(color: .black.opacity(0.38), location: 0.28),
                                   .init(color: .black.opacity(0.12), location: 0.5),
                                   .init(color: .clear, location: 0.72)],
                           startPoint: .top, endPoint: .bottom)
                .ignoresSafeArea()
                .allowsHitTesting(false)
                .accessibilityHidden(true)
        }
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
            TextField("书名、作者、章节", text: $q).tint(.textSelection833)
                .focused($focused)
                .submitLabel(.search)
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .font(.system(size: 16))
                .tint(Self.accent560)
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
                .accessibilityLabel("清除搜索").hit44(7)   // 663 清除钮30扩命中区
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
            Image(systemName: "books.vertical").font(.title2).foregroundStyle(Self.accent560)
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
                        .buttonStyle(.plain).hit44(12)   // 663 区头小字钮（清除/换一批）扩命中区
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
            .foregroundStyle(on ? Color(red: 0.10, green: 0.11, blue: 0.14) : Color.white)   // 1001 选中胶囊深字去紫
            .padding(.horizontal, 14)
            .frame(height: 34)
            .background {
                if on {
                    Capsule().fill(Self.accent560)
                } else {
                    MusicGlassSurface(shape: Capsule(), tint: AudiobookSheet555.tint.opacity(0.40), clear: true)
                }
            }
            .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .hit44(5)   // 663 搜索胶囊34（最近/快速筛选/结果分类）扩命中区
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

    /// 命中词高亮（1001 浅蓝灰 accent）
    private func marked560(_ text: String) -> AttributedString {
        var out = AttributedString(text)
        let t: String = trimmed
        guard !t.isEmpty,
              let r = text.range(of: t, options: [.caseInsensitive]),
              let ar = Range(r, in: out) else { return out }
        out[ar].foregroundColor = Self.accent560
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
            .accessibilityLabel(now && player.playing ? "暂停" : "播放\(b.title)").hit44(5)   // 663 搜索行播放钮34扩命中区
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
                            Capsule().fill(Self.accent560)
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
