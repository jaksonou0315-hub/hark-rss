import SwiftUI

// MARK: - 有声书底部弹出菜单（1.23.555，用户代码包 7 份 HTML 规格）
// 首页三点 / 详情页三点 / 长按有声书 / 播放页三点 / 目录 /
// 睡眠定时 / 长按单集，七个统一底部弹窗，复用 552 MusicSheet552
// 外壳与行组件，色调原深紫、1001 清理为中性石墨（同主页 glassTint，
// 不写死封面色）。详情/长按书原 18 项平铺滚动改收听/离线/整理
// 三组；「始终保持离线」「在首页显示」开关行；「移除缓存」
// 「清除收听位置」不删文件去红色；真删源文件红字垫底二次确认。

enum AudiobookSheet555 {
    /// 1001 中性石墨 tint（原深紫清理）：同 AudiobookTheme.glassTint，
    /// 搜索页玻璃/弹窗共用，白字可读、不带紫。
    static let tint = AudiobookTheme.glassTint
}

/// 开关行：图标 + 标题（+副说明）+ 右侧开关（HTML .sw，绿 #34c759）
struct AudiobookSwitchRow555: View {
    var title: String
    var icon: String
    var subtitle: String = ""
    var isOn: Bool
    var action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 0) {
                Image(systemName: icon)
                    .font(.system(size: 19))
                    .frame(width: 24)
                    .padding(.trailing, 14)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title).font(.system(size: 16)).lineLimit(1).minimumScaleFactor(0.7)
                    if !subtitle.isEmpty {
                        Text(subtitle).font(.system(size: 11.5))
                            .foregroundStyle(Color.white.opacity(0.55)).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                ZStack(alignment: isOn ? .trailing : .leading) {
                    Capsule().fill(isOn ? Color(red: 0.204, green: 0.78, blue: 0.349)
                                        : Color.white.opacity(0.3))
                        .frame(width: 51, height: 31)
                    Circle().fill(Color.white)
                        .frame(width: 27, height: 27)
                        .padding(.horizontal, 2)
                        .shadow(color: Color.black.opacity(0.25), radius: 2, y: 1)
                }
                .animation(.spring(response: 0.3, dampingFraction: 0.85), value: isOn)
            }
            .foregroundStyle(Color.white)
            .padding(.horizontal, 16)
            .frame(height: subtitle.isEmpty ? 46 : 56)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .accessibilityLabel(title)
        .accessibilityValue(isOn ? "开" : "关")
    }
}

// MARK: - 长按有声书全局宿主（同 TrackMenu550Center 做法）

@MainActor
final class BookSheet555Center: ObservableObject {
    static let shared = BookSheet555Center()

    struct Item {
        let id = UUID()
        var book: MusicAlbum
        var onEdit: () -> Void
        var onCover: () -> Void
        var onOnlineCover: (() -> Void)? = nil
    }

    @Published private(set) var item: Item?

    private var gen935 = 0
    private var gateToken941: UUID?   // 941 MenuGate 持有者 token 精确配对
    func show(_ newItem: Item) {
        gen935 += 1
        if item == nil, gateToken941 == nil { gateToken941 = MenuGate.opened(tracked: true) }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { item = newItem }
    }

    func close() {
        guard item != nil else { return }
        if let t = gateToken941 { gateToken941 = nil; MenuGate.closed(t) }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { item = nil }
    }

    /// 关弹窗后再执行（编辑/选图/删除确认不被弹窗动画盖住）
    /// 941 分型：呈现类带代次（延迟期间又开新菜单则旧动作作废，不打进
    /// 新弹窗）；数据类（播放/收藏/进度/加歌单等）到时必执行，原一律
    /// 带代次会因 0.45 秒内重开菜单被静默吞掉。
    func run(_ kind941: MusicDelayedRun935.Kind941 = .data, _ action: @escaping () -> Void) {
        close()
        guard kind941 == .present else {
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { action() }
            return
        }
        let g = gen935
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { if self.gen935 == g { action() } }
    }
}

struct BookSheet555Host: View {
    @ObservedObject private var center = BookSheet555Center.shared

    var body: some View {
        ZStack {
            if let item = center.item {
                MusicSheet552(tint: AudiobookSheet555.tint, glass787: true, onClose: { if center.item?.id == item.id { center.close() } }) {
                    BookSheet555(book: item.book,
                                 onEdit: item.onEdit, onCover: item.onCover,
                                 onOnlineCover: item.onOnlineCover,
                                 run: { center.run($0, $1) })
                }
                .id(item.id)
            }
        }
    }
}

// MARK: - 详情页三点 / 长按有声书（HTML 2/3，同一张弹窗）

struct BookSheet555: View {
    var book: MusicAlbum
    var onEdit: () -> Void
    var onCover: () -> Void
    var onOnlineCover: (() -> Void)? = nil
    /// 关弹窗后执行（本地弹窗传 close+延迟，宿主传 center.run）
    var run: (MusicDelayedRun935.Kind941, @escaping () -> Void) -> Void   // 941 分型：呈现带代次，数据必执行

    @ObservedObject private var prefs = BookPrefs.shared
    @ObservedObject private var user = MusicUserData.shared
    @ObservedObject private var offline = MusicOffline.shared
    @ObservedObject private var resume = MusicResume.shared
    @State private var expand555: String?

    private let skips: [Double] = [0, -1, 5, 10, 15, 20, 30, 45, 60, 90, 120]   // 851 0=跟随全局 -1=明确不跳过

    private func toggleExpand(_ key: String) {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            expand555 = expand555 == key ? nil : key
        }
    }

    var body: some View {
        let p = prefs.get(book.id)
        let st = BookStats.listened(book)
        let allDone = !book.tracks.isEmpty && book.tracks.allSatisfy { resume.finished($0.id) }
        let fav = !book.tracks.isEmpty && book.tracks.allSatisfy { user.isFavorite($0.id) }
        let cachedCount = book.tracks.filter { offline.isCached($0) }.count
        let cached = !book.tracks.isEmpty && cachedCount == book.tracks.count
        let downloading = book.tracks.contains { offline.downloading.contains($0.id) }
        MusicSheetHead552(title: book.title.isEmpty ? "未命名" : book.title,
                          subtitle: headSub555(st.fraction)) {
            MusicCover(cover: book.cover, size: 50, corner: 10)
        }
        // 快捷排：继续播放 / 收藏 / 加入歌单 / 分享
        HStack(spacing: 8) {
            MusicSheetQuick552(title: "继续播放", icon: "play.fill",
                               disabled: book.tracks.isEmpty) {
                run(.data) { MusicPlayer.shared.play(book.tracks, start: BookStats.resumeIndex(book)) }
            }
            MusicSheetQuick552(title: fav ? "已收藏" : "收藏",
                               icon: fav ? "heart.fill" : "heart") {
                run(.data) { for t in book.tracks where user.isFavorite(t.id) == fav { user.toggleFavorite(t.id) } }
            }
            MusicSheetQuick552(title: "加入歌单", icon: "text.badge.plus",
                               open: expand555 == "playlist") {
                toggleExpand("playlist")
            }
            ShareLink(item: shareText555) {
                VStack(spacing: 5) {
                    Image(systemName: "square.and.arrow.up").font(.system(size: 21))
                    Text("分享").font(.system(size: 12)).lineLimit(1)
                }
                .foregroundStyle(Color.white)
                .frame(maxWidth: .infinity)
                .frame(height: 64)
                .sheetGroupGlass()   // 788 白7.5%圆角22无描边（与快捷格一致）
                .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
            }
            .buttonStyle(.plain)
        }
        .padding(.bottom, 12)
        if expand555 == "playlist" { playlistGroup555 }
        // 收听组
        MusicSheetGroupTitle552(text: "收听")
        MusicSheetGroup552 {
            if allDone {
                MusicSheetRow552(title: "标记为未听完", icon: "circle") {
                    run(.data) { resume.reset(book.tracks.map(\.id)) }
                }
            } else {
                MusicSheetRow552(title: "标记为已听完", icon: "checkmark.circle") {
                    run(.data) { resume.markDone(book.tracks) }
                }
            }
            MusicSheetSep552()
            MusicSheetRow552(title: "跳过片头片尾", icon: "forward.end",
                             value: skipValue555(p), chevron: true,
                             open: expand555 == "skip") {
                toggleExpand("skip")
            }
            if expand555 == "skip" { skipRows555(p) }
            MusicSheetSep552()
            // 不删文件，白字（原红色去掉）
            MusicSheetRow552(title: "清除收听位置", icon: "arrow.counterclockwise") {
                run(.data) { resume.reset(book.tracks.map(\.id)) }
            }
        }
        // 离线组
        MusicSheetGroupTitle552(text: "离线")
        MusicSheetGroup552 {
            // 933 真开关：状态存 BookPrefs（原 isOn=cached||downloading 假开关，
            // 部分缓存显关、关掉删缓存、新章节不会自动补）
            AudiobookSwitchRow555(title: "始终保持离线", icon: "arrow.down.circle",
                                  subtitle: downloading
                                      ? "正在缓存 \(cachedCount)/\(book.tracks.count) 集"
                                      : p.keepOffline933
                                          ? (cached ? "已全部缓存，新章节自动补；关掉不删已缓存"
                                                    : "已开启，缺 \(book.tracks.count - cachedCount) 集将自动缓存")
                                          : "开启后自动缓存全部 \(book.tracks.count) 集，新章节自动补",
                                  isOn: p.keepOffline933) {
                if p.keepOffline933 {
                    prefs.update(book.id) { $0.keepOffline933 = false }   // 只停自动补，不删缓存（移除缓存另行）
                } else {
                    prefs.update(book.id) { $0.keepOffline933 = true }
                    offline.download(book.tracks)   // 开关当场变，不关弹窗
                }
            }
            MusicSheetSep552()
            // 不删文件，白字（原「删除所有缓存」红色去掉）
            // 933 排队/下载中也能移除（取消队列）；原 cachedCount==0 就禁用，
            // 队列里的集无从取消，移除后还会自己下回来
            MusicSheetRow552(title: "移除缓存", icon: "trash",
                             value: downloading ? "含正在缓存的集" : cacheSizeText555,
                             disabled: cachedCount == 0 && !downloading) {
                run(.data) { book.tracks.forEach { offline.remove($0) } }
            }
        }
        // 整理组
        MusicSheetGroupTitle552(text: "整理")
        MusicSheetGroup552(last: true) {
            AudiobookSwitchRow555(title: "在首页显示", icon: "house", isOn: p.pinned) {
                prefs.update(book.id) { $0.pinned.toggle() }   // 开关当场变
            }
            MusicSheetSep552()
            MusicSheetRow552(title: p.archived ? "取消归档" : "归档",
                             icon: p.archived ? "tray.and.arrow.up" : "archivebox") {
                run(.data) { prefs.update(book.id) { $0.archived.toggle() } }
            }
            MusicSheetSep552()
            kindRow555
            MusicSheetSep552()
            MusicSheetRow552(title: "标签与封面", icon: "tag", chevron: true,
                             open: expand555 == "meta") {
                toggleExpand("meta")
            }
            if expand555 == "meta" {
                MusicSheetSubRow552(title: "编辑标签", icon: "pencil") { run(.present, onEdit) }
                MusicSheetSubRow552(title: "重新读取标签", icon: "tag") {
                    run(.data) { let b = book; readTagsToast933(b.tracks, title: "《\(b.title)》") }
                }
                MusicSheetSubRow552(title: "更换图片（相册）", icon: "photo") { run(.present, onCover) }
                if let onOnlineCover {
                    MusicSheetSubRow552(title: "在线找封面", icon: "photo.on.rectangle") {
                        run(.present, onOnlineCover)
                    }
                }
            }
            MusicSheetSep552()
            MusicSheetRow552(title: "删除…", icon: "trash", chevron: true,
                             open: expand555 == "delete") {
                toggleExpand("delete")
            }
            if expand555 == "delete" {
                MusicSheetSubRow552(title: "只从 App 移除", icon: "minus.circle") {
                    // 933 有声书扫描中不拦删除会与扫描写回打架：明说拦下
                    if MusicStore.books.scanning != nil || MusicStore.shared.scanning != nil {
                        run(.data) { MusicToast851.shared.show("正在扫描或读取标签，完成后才能移除", seconds: 3.5) }
                    } else {
                        run(.data) { MusicStore.shared.removeBookFromApp(book.id) }
                    }
                }
                // 真删源文件：唯一红字，垫底，MusicDeleteCenter 二次确认
                Button {
                    run(.present) { MusicDeleteCenter.shared.request(book.tracks) }
                } label: {
                    HStack(spacing: 0) {
                        Image(systemName: "trash")
                            .font(.system(size: 16))
                            .frame(width: 24)
                            .padding(.trailing, 14)
                        Text("删除源文件…").font(.system(size: 15)).lineLimit(1)
                        Spacer(minLength: 8)
                    }
                    .foregroundStyle(Color(red: 1, green: 0.54, blue: 0.5))
                    .padding(.leading, 54).padding(.trailing, 16)
                    .frame(height: 44)
                    .contentShape(Rectangle())
                }
                .buttonStyle(.plain)
            }
        }
    }

    private func headSub555(_ fraction: Double) -> String {
        var parts: [String] = []
        if book.artist != "未知歌手" && !book.artist.isEmpty { parts.append(book.artist) }
        parts.append("\(book.tracks.count) 集")
        parts.append("已听 " + BookStats.percentText(fraction))
        return parts.joined(separator: " · ")
    }

    private var shareText555: String {
        "《\(book.title)》" + (book.artist == "未知歌手" ? "" : " \(book.artist)")
            + " · \(book.tracks.count) 章"
    }

    private func skipValue555(_ p: BookPrefs.Book) -> String {
        // 851 显示实际生效值（含跟随全局/明确不跳过），不拿原始哨兵值报数
        let i = prefs.intro(for: book.id), o = prefs.outro(for: book.id)
        if i == 0 && o == 0 { return "关" }
        return "头 \(Int(i)) 秒 · 尾 \(Int(o)) 秒"
    }

    @ViewBuilder private func skipRows555(_ p: BookPrefs.Book) -> some View {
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

    private var cacheSizeText555: String {
        var bytes: Int64 = 0
        for t in book.tracks {
            if let u = offline.localURL(t),
               let n = (try? FileManager.default.attributesOfItem(atPath: u.path))?[.size] as? NSNumber {
                bytes += n.int64Value
            }
        }
        return ByteCountFormatter.string(fromByteCount: bytes, countStyle: .file)
    }

    private var playlistGroup555: some View {
        MusicSheetGroup552 {
            MusicSheetSubRow552(title: "新建歌单并加入", icon: "plus") {
                run(.data) { user.newPlaylist("新歌单 \(user.playlists.count + 1)", tracks: book.tracks.map(\.id)) }
            }
            if user.playlists.count > 4 {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) { playlistRows555 }
                }
                .frame(height: 184)
            } else {
                playlistRows555
            }
        }
    }

    @ViewBuilder private var playlistRows555: some View {
        ForEach(user.playlists) { pl in
            MusicSheetSubRow552(title: pl.name, icon: "music.note.list") {
                run(.data) { user.add(book.tracks.map(\.id), to: pl.id) }
            }
        }
    }

    /// 移到音乐 / 移到有声书（整本一起移，同 KindMarkButton 逻辑）
    @ViewBuilder private var kindRow555: some View {
        if let t = book.tracks.first {
            let store = MusicStore.shared
            let folderMusic = store.folderKind(of: t) == .music
            if store.kind(of: t) == .music {
                MusicSheetRow552(title: "移到有声书", icon: "book") {
                    run(.data) { prefs.update(book.id) { $0.asMusic = false; $0.asBook = folderMusic } }
                }
            } else {
                MusicSheetRow552(title: "移到音乐", icon: "music.note") {
                    run(.data) { prefs.update(book.id) { $0.asBook = false; $0.asMusic = !folderMusic } }
                }
            }
        }
    }
}

// MARK: - 长按单集（HTML 7）

struct EpisodeSheet555: View {
    var track: MusicTrack
    var bookTitle: String
    var onEdit: (() -> Void)? = nil
    var run: (MusicDelayedRun935.Kind941, @escaping () -> Void) -> Void   // 941 分型：呈现带代次，数据必执行

    @ObservedObject private var user = MusicUserData.shared
    @ObservedObject private var fav = FavoriteManager.shared
    @ObservedObject private var offline = MusicOffline.shared
    @ObservedObject private var resume = MusicResume.shared
    @State private var expand555: String?

    private func toggleExpand(_ key: String) {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
            expand555 = expand555 == key ? nil : key
        }
    }

    var body: some View {
        let t = track
        let done = resume.finished(t.id)
        MusicSheetHead552(title: t.title.isEmpty ? "未命名" : t.title,
                          subtitle: [bookTitle, t.duration.map { MusicTime.text($0) } ?? ""]
                              .filter { !$0.isEmpty }.joined(separator: " · ")) {
            MusicCover(cover: t.cover, size: 50, corner: 10)
        }
        // 快捷排：下一首 / 收藏 / 加入歌单 / 缓存
        HStack(spacing: 8) {
            MusicSheetQuick552(title: "下一首", icon: "text.insert") {
                run(.data) { MusicPlayer.shared.playNext(t) }
            }
            MusicSheetQuick552(title: fav.isTrackFavorite(t.id) ? "已收藏" : "收藏",
                               icon: fav.isTrackFavorite(t.id) ? "heart.fill" : "heart") {
                run(.data) { FavoriteManager.shared.toggleTrack(t.id) }
            }
            MusicSheetQuick552(title: "加入歌单", icon: "text.badge.plus",
                               open: expand555 == "playlist") {
                toggleExpand("playlist")
            }
            if offline.isCached(t) {
                MusicSheetQuick552(title: "删缓存", icon: "arrow.down.circle.dotted") {
                    run(.data) { offline.remove(t) }
                }
            } else {
                MusicSheetQuick552(title: "缓存", icon: "arrow.down.circle") {
                    run(.data) { offline.download([t]) }
                }
            }
        }
        .padding(.bottom, 12)
        if expand555 == "playlist" {
            MusicSheetGroup552 {
                MusicSheetSubRow552(title: "新建歌单并加入", icon: "plus") {
                    run(.data) { user.newPlaylist("新歌单 \(user.playlists.count + 1)", tracks: [t.id]) }
                }
                if user.playlists.count > 4 {
                    ScrollView(showsIndicators: false) {
                        VStack(spacing: 0) { playlistRows555(t) }
                    }
                    .frame(height: 184)
                } else {
                    playlistRows555(t)
                }
            }
        }
        MusicSheetGroup552 {
            if done {
                MusicSheetRow552(title: "标记为未听", icon: "circle") {
                    run(.data) { resume.reset([t.id]) }
                }
            } else {
                MusicSheetRow552(title: "标记为已听完", icon: "checkmark.circle") {
                    run(.data) { resume.markDone([t]) }
                }
            }
            MusicSheetSep552()
            // 不删文件，白字
            MusicSheetRow552(title: "清除收听位置", icon: "arrow.counterclockwise") {
                run(.data) { resume.reset([t.id]) }
            }
            MusicSheetSep552()
            MusicSheetRow552(title: "标签与元数据", icon: "tag", chevron: true,
                             open: expand555 == "meta") {
                toggleExpand("meta")
            }
            if expand555 == "meta" {
                if let onEdit {
                    MusicSheetSubRow552(title: "编辑标签", icon: "pencil") { run(.present, onEdit) }
                } else {
                    MusicSheetSubRow552(title: "编辑标签", icon: "pencil") {
                        run(.present) { MusicEditCenter.shared.show(.track(t)) }
                    }
                    MusicSheetSubRow552(title: "刮削元数据", icon: "wand.and.stars") {
                        run(.present) { MusicEditCenter.shared.show(.scrape(t)) }
                    }
                }
                MusicSheetSubRow552(title: "重新读取标签", icon: "tag") {
                    run(.data) { readTagsToast933([t], title: "「\(t.title)」") }
                }
            }
            MusicSheetSep552()
            kindRow555(t)
        }
        MusicSheetGroup552(last: true) {
            MusicSheetRow552(title: "删除源文件…", icon: "trash", red: true) {
                run(.present) { MusicDeleteCenter.shared.request([t]) }
            }
        }
    }

    @ViewBuilder private func playlistRows555(_ t: MusicTrack) -> some View {
        ForEach(user.playlists) { pl in
            MusicSheetSubRow552(title: pl.name, icon: "music.note.list") {
                run(.data) { user.add([t.id], to: pl.id) }
            }
        }
    }

    @ViewBuilder private func kindRow555(_ t: MusicTrack) -> some View {
        let store = MusicStore.shared
        let folderMusic = store.folderKind(of: t) == .music
        if store.kind(of: t) == .music {
            MusicSheetRow552(title: "移到有声书", icon: "book") {
                run(.data) { BookPrefs.shared.update(t.albumKey) { $0.asMusic = false; $0.asBook = folderMusic } }
            }
        } else {
            MusicSheetRow552(title: "移到音乐", icon: "music.note") {
                run(.data) { BookPrefs.shared.update(t.albumKey) { $0.asBook = false; $0.asMusic = !folderMusic } }
            }
        }
    }
}

// MARK: - 667 有声书播放页弹窗（用户 SwiftUI：中性深底不用紫、平底组卡）
// 目录 large / 睡眠定时定高380 / 三点定高330（Audiobook.swift），
// 经 MusicSheet552 neutral667 + 623 系统 sheet 呈现，圆角22。

struct SheetHeader667<Leading: View>: View {
    var title: String
    var sub: String? = nil
    var onDone: () -> Void
    @ViewBuilder var leading: () -> Leading
    var body: some View {
        ZStack {
            VStack(spacing: 2) {
                Text(title).font(.system(size: 17, weight: .bold)).foregroundStyle(Color.white)
                if let sub {
                    Text(sub).font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.5))
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            HStack {
                leading()
                Spacer(minLength: 8)
                Button("完成", action: onDone)
                    .font(.system(size: 16, weight: .bold)).foregroundStyle(Color.white)
                    .buttonStyle(.plain).hit44(12)
            }
        }
        .frame(height: 44)
        .padding(.top, 14)
    }
}

extension SheetHeader667 where Leading == EmptyView {
    init(title: String, sub: String? = nil, onDone: @escaping () -> Void) {
        self.title = title; self.sub = sub; self.onDone = onDone
        self.leading = { EmptyView() }
    }
}

struct Group14_667<Content: View>: View {
    @ViewBuilder var content: () -> Content
    var body: some View {
        VStack(spacing: 0) { content() }
            .sheetGroupGlass()   // 788 白7.5%圆角22无描边
            .clipShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
    }
}

struct SheetRow667: View {
    var icon: String
    var title: String
    var trailing: String? = nil
    var chevron = false
    var action: () -> Void = {}
    var body: some View {
        Button(action: action) {
            HStack(spacing: 12) {
                Image(systemName: icon).frame(width: 20)
                    .foregroundStyle(Color.white)
                Text(title).foregroundStyle(Color.white).lineLimit(1).minimumScaleFactor(0.7)
                Spacer(minLength: 8)
                if let trailing {
                    Text(trailing).font(.system(size: 13))
                        .foregroundStyle(Color.white.opacity(0.5)).lineLimit(1)
                }
                if chevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.3))
                }
            }
            .font(.system(size: 15))
            .padding(.horizontal, 14).frame(height: 48)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

struct SheetSep667: View {
    var body: some View {
        SheetDivider()   // 788 白10%左距52
    }
}

// MARK: - 睡眠定时（667：定高380、分钟网格、平底组卡）

struct SleepSheet555: View {
    /// 当前集剩余秒（播完本集/2 集右值），无则 0
    var chapterRemaining: Double = 0
    var tint1058: Color? = nil   // 1058 手机400版：封面色平面实底去玻璃；默认nil原石墨玻璃不变
    var onClose: () -> Void

    @ObservedObject private var player = MusicPlayer.shared
    @State private var custom555 = false
    @State private var customMinutes555 = 20

    var body: some View {
        MusicSheet552(tint: tint1058 ?? AudiobookSheet555.tint, size623: .height667(380),
                      neutral667: true, glass787: tint1058 == nil,
                      flat1058: tint1058, onClose: onClose) {
            ScrollView(showsIndicators: false) {
                VStack(spacing: 12) {
                    // 定时进行中副题显示真实剩余（原大倒计时收进副题，380 定高放得下）
                    TimelineView(.periodic(from: .now, by: 1)) { _ in
                        SheetHeader667(title: "睡眠定时", sub: headerSub667, onDone: onClose)
                    }
                    if player.sleepAt != nil || player.sleepChapterEnd {
                        Group14_667 {
                            SheetRow667(icon: "moon.zzz", title: "关闭定时") {
                                player.setSleep(minutes: nil)
                                onClose()
                            }
                        }
                    }
                    let cols = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)
                    LazyVGrid(columns: cols, spacing: 8) {
                        ForEach([5, 10, 15, 30, 45, 60, 90], id: \.self) { m in
                            minuteCell667(m)
                        }
                        cell667("…", "自定义", on: custom555) {
                            withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                                custom555.toggle()
                            }
                        }
                    }
                    if custom555 {
                        Group14_667 {
                            HStack(spacing: 12) {
                                Button { customMinutes555 = max(1, customMinutes555 - 5) } label: {
                                    Image(systemName: "minus.circle").font(.system(size: 22))
                                }
                                .buttonStyle(.plain).hit44(11)
                                Text("\(customMinutes555) 分钟")
                                    .font(.system(size: 17, weight: .semibold)).monospacedDigit()
                                    .frame(maxWidth: .infinity)
                                Button { customMinutes555 = min(600, customMinutes555 + 5) } label: {
                                    Image(systemName: "plus.circle").font(.system(size: 22))
                                }
                                .buttonStyle(.plain).hit44(11)
                                Button("开始") {
                                    player.setSleep(minutes: customMinutes555)
                                    onClose()
                                }
                                .font(.system(size: 15, weight: .bold))
                                .foregroundStyle(Color.black)
                                .padding(.horizontal, 16).frame(height: 36)
                                .background { Capsule().fill(Color.white) }
                                .buttonStyle(.plain)
                            }
                            .foregroundStyle(Color.white)
                            .padding(.horizontal, 14).frame(height: 56)
                        }
                    }
                    Group14_667 {
                        SheetRow667(icon: "forward.end", title: "播完本集停止",
                                    trailing: chapterRemaining > 0
                                        ? "剩 \(max(1, Int(chapterRemaining / 60))) 分钟" : nil) {
                            player.setSleep(minutes: nil, chapterEnd: true, chapters: 1)
                            onClose()
                        }
                        SheetSep667()
                        SheetRow667(icon: "forward.end.alt", title: "播完 2 集停止", chevron: true) {
                            player.setSleep(minutes: nil, chapterEnd: true, chapters: 2)
                            onClose()
                        }
                    }
                }
            }
        }
    }

    private func cell667(_ big: String, _ small: String, on: Bool,
                         action: @escaping () -> Void) -> some View {
        Button(action: action) {
            VStack(spacing: 2) {
                Text(big).font(.system(size: 20, weight: .bold)).monospacedDigit()
                Text(small).font(.system(size: 11)).foregroundStyle(Color.white.opacity(0.5))
            }
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity, minHeight: 60)
            .background(RoundedRectangle(cornerRadius: 22, style: .continuous)
                .fill(Color.white.opacity(on ? 0.12 : 0.075)))   // 788 sheetGroupGlass 同值
            .contentShape(RoundedRectangle(cornerRadius: 22, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private func minuteCell667(_ m: Int) -> some View {
        let on = player.sleepAt.map { abs($0.timeIntervalSinceNow - Double(m) * 60) < 30 } ?? false
        return cell667("\(m)", "分钟", on: on) {
            player.setSleep(minutes: m)
            onClose()
        }
    }

    private var headerSub667: String {
        if let end = player.sleepAt {
            let s = max(0, Int(end.timeIntervalSinceNow))
            let f = DateFormatter(); f.dateFormat = "HH:mm"
            return "还剩 \(String(format: "%d:%02d", s / 60, s % 60)) · \(f.string(from: end)) 停止"
        }
        if player.sleepChapterEnd {
            return player.sleepChaptersLeft > 1 ? "播完 2 集停止" : "播完本集停止"
        }
        return "到时间后暂停播放"   // 851 实际是到时硬停，文案不再承诺淡出
    }
}

// MARK: - 目录（667：large、打开定位当前集、倒序、目录/书签分段）

struct TocSheet555: View {
    var book: MusicAlbum
    var tint1058: Color? = nil   // 1058 手机400版：封面色平面实底去玻璃；默认nil原石墨玻璃不变
    var onClose: () -> Void

    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var resume = MusicResume.shared
    @ObservedObject private var prefs = BookPrefs.shared
    @State private var reversed555 = false
    @State private var showMarks667 = false

    private var currentIndex667: Int? {
        guard let id = player.current?.id else { return nil }
        return book.tracks.firstIndex { $0.id == id }
    }

    var body: some View {
        let st = BookStats.listened(book)
        let order: [Int] = reversed555
            ? Array(book.tracks.indices.reversed())
            : Array(book.tracks.indices)
        MusicSheet552(tint: tint1058 ?? AudiobookSheet555.tint, size623: .large,
                      neutral667: true, glass787: tint1058 == nil,
                      flat1058: tint1058, onClose: onClose) {
            SheetHeader667(title: "目录",
                           sub: "\(book.tracks.count) 集 · 已听 " + BookStats.percentText(st.fraction),
                           onDone: onClose) {
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        reversed555.toggle()
                    }
                } label: {
                    Label(reversed555 ? "正序" : "倒序", systemImage: "arrow.up.arrow.down")
                        .font(.system(size: 14)).foregroundStyle(Color.white.opacity(0.7))
                }
                .buttonStyle(.plain).hit44(12)
                .opacity(showMarks667 ? 0 : 1)
                .allowsHitTesting(!showMarks667)
            }
            // 书签列表放进目录页（667 点书签直接加，列表/删除在这里）
            HStack(spacing: 8) {
                seg667("目录", on: !showMarks667) { showMarks667 = false }
                seg667("书签", on: showMarks667) { showMarks667 = true }
                Spacer(minLength: 0)
                if Set(book.tracks.compactMap(\.disc)).count > 1,
                   let d = currentIndex667.flatMap({ book.tracks[$0].disc }) ?? book.tracks.first?.disc {
                    Text("第 \(d) 季").font(.system(size: 13, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.7))
                }
            }
            .padding(.top, 10).padding(.bottom, 6)
            if book.tracks.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "list.bullet").font(.system(size: 26))
                        .foregroundStyle(Color.white.opacity(0.4))
                    Text("这本书还没有章节").font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.85))
                    Text("章节扫描完成后会显示在这里")
                        .font(.system(size: 13)).foregroundStyle(Color.white.opacity(0.5))
                }
                .frame(maxWidth: .infinity).padding(.top, 48)
            } else if showMarks667 {
                marksList667
            } else {
                ScrollViewReader { proxy in
                    ScrollView(showsIndicators: false) {
                        LazyVStack(spacing: 0) {
                            ForEach(Array(order.enumerated()), id: \.element) { pos, i in
                                if pos > 0 {
                                    SheetDivider(inset: 0)
                                        .padding(.leading, 42)
                                }
                                tocRow667(i).id(book.tracks[i].id)
                            }
                        }
                        .padding(.bottom, 8)
                    }
                    .onAppear {
                        // 打开就定位到当前集（下一帧等列表建好）
                        if let id = player.current?.id,
                           book.tracks.contains(where: { $0.id == id }) {
                            DispatchQueue.main.async { proxy.scrollTo(id, anchor: .center) }
                        }
                    }
                }
            }
        }
    }

    private func seg667(_ title: String, on: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 14, weight: on ? .semibold : .regular))
                .foregroundStyle(on ? Color.black : Color.white.opacity(0.8))
                .padding(.horizontal, 14).frame(height: 32)
                .background(Capsule().fill(on ? Color.white : Color.white.opacity(0.10)))
                .contentShape(Capsule())
        }
        .buttonStyle(.plain).hit44(6)
    }

    // 全书书签：按集序 + 时间排，点跳过去、垃圾桶删
    @ViewBuilder private var marksList667: some View {
        let rows: [(idx: Int, sec: Double)] = book.tracks.indices.flatMap { i in
            (prefs.marks[book.tracks[i].id] ?? []).map { (idx: i, sec: $0) }
        }
        ScrollView(showsIndicators: false) {
            if rows.isEmpty {
                VStack(spacing: 8) {
                    Image(systemName: "bookmark").font(.system(size: 26))
                        .foregroundStyle(Color.white.opacity(0.4))
                    Text("还没有书签").font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(Color.white.opacity(0.85))
                    Text("播放时点工具栏「书签」就在当前位置添加")
                        .font(.system(size: 13)).foregroundStyle(Color.white.opacity(0.5))
                }
                .frame(maxWidth: .infinity).padding(.top, 48)
            } else {
                LazyVStack(spacing: 0) {
                    ForEach(Array(rows.enumerated()), id: \.offset) { pos, r in
                        if pos > 0 {
                            SheetDivider()
                        }
                        markRow667(r.idx, sec: r.sec)
                    }
                }
                .padding(.bottom, 8)
            }
        }
    }

    private func markRow667(_ i: Int, sec: Double) -> some View {
        let t = book.tracks[i]
        let name = EpisodeTitle665(raw: t.title, bookTitle: book.title).name
        return HStack(spacing: 12) {
            Button {
                if player.current?.id == t.id {
                    player.seek(sec)
                } else if player.queue.map(\.id) == book.tracks.map(\.id) {
                    player.jump(to: i)
                    seekLater667(t.id, sec)
                } else {
                    player.play(book.tracks, start: i)
                    seekLater667(t.id, sec)
                }
                onClose()
            } label: {
                HStack(spacing: 12) {
                    Image(systemName: "bookmark.fill")
                        .font(.system(size: 13)).foregroundStyle(Color.white.opacity(0.6))
                        .frame(width: 26)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("第 \(i + 1) 集 · \(name)")
                            .font(.system(size: 15, weight: .semibold))
                            .foregroundStyle(Color.white).lineLimit(1)
                        Text(MusicTime.text(sec))
                            .font(.system(size: 12)).monospacedDigit()
                            .foregroundStyle(Color.white.opacity(0.5))
                    }
                    Spacer(minLength: 8)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                prefs.removeMark(t.id, sec)
            } label: {
                Image(systemName: "trash").font(.system(size: 15))
                    .foregroundStyle(Color.white.opacity(0.55))
                    .frame(width: 40, height: 44).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityLabel("删除书签")
        }
        .padding(.vertical, 6).frame(minHeight: 56)
    }

    private func seekLater667(_ trackId: String, _ sec: Double) {
        // 851 不再固定 0.8 秒猜加载：等章节就绪（时长读到）再 seek，超时 toast 提示
        MusicPlayer.shared.seekWhenReady851(trackId: trackId, sec: sec)
    }

    @ViewBuilder private func tocRow667(_ i: Int) -> some View {
        let t = book.tracks[i]
        let cur = player.current?.id == t.id
        let done = resume.finished(t.id)
        let title = EpisodeTitle665(raw: t.title, bookTitle: book.title)
        let accent = Color(red: 0.79, green: 0.75, blue: 1.0)
        Button {
            if player.queue.map(\.id) == book.tracks.map(\.id) {
                player.jump(to: i)
            } else {
                player.play(book.tracks, start: i)
            }
            onClose()
        } label: {
            HStack(spacing: 12) {
                Group {
                    if done && !cur { Image(systemName: "checkmark") }
                    else { Text("\(i + 1)") }
                }
                .font(.system(size: 13).monospacedDigit())
                .foregroundStyle(cur ? accent : Color.white.opacity(0.4))
                .frame(width: 26)
                VStack(alignment: .leading, spacing: 2) {
                    Text(title.name)
                        .font(.system(size: 15, weight: .semibold))
                        .foregroundStyle(cur ? accent : (done ? Color.white.opacity(0.45) : Color.white))
                        .lineLimit(1)
                    if cur {
                        MusicClockView { e in
                            let remain = "剩 " + MusicTime.text(max(0, player.duration - e))
                            let sub = [title.code, remain].compactMap { $0 }.joined(separator: " · ")
                            VStack(alignment: .leading, spacing: 3) {
                                Text(sub).font(.system(size: 11))
                                    .foregroundStyle(Color.white.opacity(0.42)).lineLimit(1)
                                ProgressView(value: min(1, max(0, e / max(player.duration, 1))))
                                    .tint(accent)
                                    .frame(maxWidth: 200)
                                    .scaleEffect(x: 1, y: 0.8, anchor: .leading)
                            }
                        }
                    } else if let code = title.code {
                        Text(code).font(.system(size: 11))
                            .foregroundStyle(Color.white.opacity(0.42)).lineLimit(1)
                    }
                }
                Spacer(minLength: 8)
                Text(done && !cur ? "已听完"
                     : (cur ? "" : (t.duration.map { $0 > 0 ? MusicTime.text($0) : "" } ?? "")))
                    .font(.system(size: 12).monospacedDigit())
                    .foregroundStyle(Color.white.opacity(0.45))
            }
            .padding(.horizontal, 8).padding(.vertical, 6)
            .frame(minHeight: 56)
            .background {
                if cur {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white.opacity(0.08))
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
