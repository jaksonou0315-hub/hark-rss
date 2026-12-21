import SwiftUI

// MARK: - 有声书底部弹出菜单（1.23.555，用户代码包 7 份 HTML 规格）
// 首页三点 / 详情页三点 / 长按有声书 / 播放页三点 / 目录 /
// 睡眠定时 / 长按单集，七个统一底部弹窗，复用 552 MusicSheet552
// 外壳与行组件，色调换有声书深紫（HTML sheet 底 rgba(70,64,84,.68)，
// 不写死封面色）。详情/长按书原 18 项平铺滚动改收听/离线/整理
// 三组；「始终保持离线」「在首页显示」开关行；「移除缓存」
// 「清除收听位置」不删文件去红色；真删源文件红字垫底二次确认。

enum AudiobookSheet555 {
    /// 深紫 tint（HTML rgba(70,64,84) 提亮，玻璃底衬下呈深紫）
    static let tint = Color(red: 104 / 255, green: 94 / 255, blue: 134 / 255)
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

    func show(_ newItem: Item) {
        if item == nil { MenuGate.opened() }
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { item = newItem }
    }

    func close() {
        guard item != nil else { return }
        MenuGate.closed()
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { item = nil }
    }

    /// 关弹窗后再执行（编辑/选图/删除确认不被弹窗动画盖住）
    func run(_ action: @escaping () -> Void) {
        close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { action() }   // 623 等系统 sheet 收完再推页/弹呈现
    }
}

struct BookSheet555Host: View {
    @ObservedObject private var center = BookSheet555Center.shared

    var body: some View {
        ZStack {
            if let item = center.item {
                MusicSheet552(tint: AudiobookSheet555.tint, onClose: { center.close() }) {
                    BookSheet555(book: item.book,
                                 onEdit: item.onEdit, onCover: item.onCover,
                                 onOnlineCover: item.onOnlineCover,
                                 run: { center.run($0) })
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
    var run: (@escaping () -> Void) -> Void

    @ObservedObject private var prefs = BookPrefs.shared
    @ObservedObject private var user = MusicUserData.shared
    @ObservedObject private var offline = MusicOffline.shared
    @ObservedObject private var resume = MusicResume.shared
    @State private var expand555: String?

    private let skips: [Double] = [0, 5, 10, 15, 20, 30, 45, 60, 90, 120]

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
                run { MusicPlayer.shared.play(book.tracks, start: BookStats.resumeIndex(book)) }
            }
            MusicSheetQuick552(title: fav ? "已收藏" : "收藏",
                               icon: fav ? "heart.fill" : "heart") {
                run { for t in book.tracks where user.isFavorite(t.id) == fav { user.toggleFavorite(t.id) } }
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
                .background {
                    MusicGlassSurface(shape: RoundedRectangle(cornerRadius: 16, style: .continuous),
                                      tint: Color.white.opacity(0.12), clear: true)
                }
                .overlay {
                    RoundedRectangle(cornerRadius: 16, style: .continuous)
                        .stroke(Color.white.opacity(0.18), lineWidth: 0.5)
                }
                .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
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
                    run { resume.reset(book.tracks.map(\.id)) }
                }
            } else {
                MusicSheetRow552(title: "标记为已听完", icon: "checkmark.circle") {
                    run { resume.markDone(book.tracks) }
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
                run { resume.reset(book.tracks.map(\.id)) }
            }
        }
        // 离线组
        MusicSheetGroupTitle552(text: "离线")
        MusicSheetGroup552 {
            AudiobookSwitchRow555(title: "始终保持离线", icon: "arrow.down.circle",
                                  subtitle: downloading
                                      ? "正在缓存 \(cachedCount)/\(book.tracks.count) 集"
                                      : "自动缓存全部 \(book.tracks.count) 集",
                                  isOn: cached || downloading) {
                if cached || downloading {
                    run { book.tracks.forEach { offline.remove($0) } }
                } else {
                    offline.download(book.tracks)   // 开关当场变，不关弹窗
                }
            }
            MusicSheetSep552()
            // 不删文件，白字（原「删除所有缓存」红色去掉）
            MusicSheetRow552(title: "移除缓存", icon: "trash",
                             value: cacheSizeText555,
                             disabled: cachedCount == 0) {
                run { book.tracks.forEach { offline.remove($0) } }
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
                run { prefs.update(book.id) { $0.archived.toggle() } }
            }
            MusicSheetSep552()
            kindRow555
            MusicSheetSep552()
            MusicSheetRow552(title: "标签与封面", icon: "tag", chevron: true,
                             open: expand555 == "meta") {
                toggleExpand("meta")
            }
            if expand555 == "meta" {
                MusicSheetSubRow552(title: "编辑标签", icon: "pencil") { run(onEdit) }
                MusicSheetSubRow552(title: "重新读取标签", icon: "tag") {
                    run { let b = book; Task { await MusicStore.shared.readTags(book: b) } }
                }
                MusicSheetSubRow552(title: "更换图片（相册）", icon: "photo") { run(onCover) }
                if let onOnlineCover {
                    MusicSheetSubRow552(title: "在线找封面", icon: "photo.on.rectangle") {
                        run(onOnlineCover)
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
                    run { MusicStore.shared.removeBookFromApp(book.id) }
                }
                // 真删源文件：唯一红字，垫底，MusicDeleteCenter 二次确认
                Button {
                    run { MusicDeleteCenter.shared.request(book.tracks) }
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
        if p.intro == 0 && p.outro == 0 { return "关" }
        return "头 \(Int(p.intro)) 秒 · 尾 \(Int(p.outro)) 秒"
    }

    @ViewBuilder private func skipRows555(_ p: BookPrefs.Book) -> some View {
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
                run { user.newPlaylist("新歌单 \(user.playlists.count + 1)", tracks: book.tracks.map(\.id)) }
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
                run { user.add(book.tracks.map(\.id), to: pl.id) }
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
                    run { prefs.update(book.id) { $0.asMusic = false; $0.asBook = folderMusic } }
                }
            } else {
                MusicSheetRow552(title: "移到音乐", icon: "music.note") {
                    run { prefs.update(book.id) { $0.asBook = false; $0.asMusic = !folderMusic } }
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
    var run: (@escaping () -> Void) -> Void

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
                run { MusicPlayer.shared.playNext(t) }
            }
            MusicSheetQuick552(title: fav.isTrackFavorite(t.id) ? "已收藏" : "收藏",
                               icon: fav.isTrackFavorite(t.id) ? "heart.fill" : "heart") {
                run { FavoriteManager.shared.toggleTrack(t.id) }
            }
            MusicSheetQuick552(title: "加入歌单", icon: "text.badge.plus",
                               open: expand555 == "playlist") {
                toggleExpand("playlist")
            }
            if offline.isCached(t) {
                MusicSheetQuick552(title: "删缓存", icon: "arrow.down.circle.dotted") {
                    run { offline.remove(t) }
                }
            } else {
                MusicSheetQuick552(title: "缓存", icon: "arrow.down.circle") {
                    run { offline.download([t]) }
                }
            }
        }
        .padding(.bottom, 12)
        if expand555 == "playlist" {
            MusicSheetGroup552 {
                MusicSheetSubRow552(title: "新建歌单并加入", icon: "plus") {
                    run { user.newPlaylist("新歌单 \(user.playlists.count + 1)", tracks: [t.id]) }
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
                    run { resume.reset([t.id]) }
                }
            } else {
                MusicSheetRow552(title: "标记为已听完", icon: "checkmark.circle") {
                    run { resume.markDone([t]) }
                }
            }
            MusicSheetSep552()
            // 不删文件，白字
            MusicSheetRow552(title: "清除收听位置", icon: "arrow.counterclockwise") {
                run { resume.reset([t.id]) }
            }
            MusicSheetSep552()
            MusicSheetRow552(title: "标签与元数据", icon: "tag", chevron: true,
                             open: expand555 == "meta") {
                toggleExpand("meta")
            }
            if expand555 == "meta" {
                if let onEdit {
                    MusicSheetSubRow552(title: "编辑标签", icon: "pencil") { run(onEdit) }
                } else {
                    MusicSheetSubRow552(title: "编辑标签", icon: "pencil") {
                        run { MusicEditCenter.shared.show(.track(t)) }
                    }
                    MusicSheetSubRow552(title: "刮削元数据", icon: "wand.and.stars") {
                        run { MusicEditCenter.shared.show(.scrape(t)) }
                    }
                }
                MusicSheetSubRow552(title: "重新读取标签", icon: "tag") {
                    run { Task { await MusicStore.shared.readTags(tracks: [t], title: "「\(t.title)」") } }
                }
            }
            MusicSheetSep552()
            kindRow555(t)
        }
        MusicSheetGroup552(last: true) {
            MusicSheetRow552(title: "删除源文件…", icon: "trash", red: true) {
                run { MusicDeleteCenter.shared.request([t]) }
            }
        }
    }

    @ViewBuilder private func playlistRows555(_ t: MusicTrack) -> some View {
        ForEach(user.playlists) { pl in
            MusicSheetSubRow552(title: pl.name, icon: "music.note.list") {
                run { user.add([t.id], to: pl.id) }
            }
        }
    }

    @ViewBuilder private func kindRow555(_ t: MusicTrack) -> some View {
        let store = MusicStore.shared
        let folderMusic = store.folderKind(of: t) == .music
        if store.kind(of: t) == .music {
            MusicSheetRow552(title: "移到有声书", icon: "book") {
                run { BookPrefs.shared.update(t.albumKey) { $0.asMusic = false; $0.asBook = folderMusic } }
            }
        } else {
            MusicSheetRow552(title: "移到音乐", icon: "music.note") {
                run { BookPrefs.shared.update(t.albumKey) { $0.asBook = false; $0.asMusic = !folderMusic } }
            }
        }
    }
}

// MARK: - 睡眠定时（HTML 6：大倒计时 + 时间格）

struct SleepSheet555: View {
    /// 当前集剩余秒（播完本集/2 集右值），无则 0
    var chapterRemaining: Double = 0
    var onClose: () -> Void

    @ObservedObject private var player = MusicPlayer.shared
    @State private var custom555 = false
    @State private var customMinutes555 = 20

    var body: some View {
        MusicSheet552(tint: AudiobookSheet555.tint, onClose: onClose) {
            VStack(spacing: 4) {
                Text("睡眠定时").font(.system(size: 17, weight: .semibold))
                Text("到时间后慢慢调低音量再暂停")
                    .font(.system(size: 13)).foregroundStyle(Color.white.opacity(0.6))
            }
            .frame(maxWidth: .infinity)
            .padding(.bottom, 10)
            // 大倒计时（真实剩余，逐秒走）
            TimelineView(.periodic(from: .now, by: 1)) { _ in
                VStack(spacing: 4) {
                    Text(countdownText555)
                        .font(.system(size: 44, weight: .semibold, design: .rounded))
                        .monospacedDigit()
                    Text(countdownSub555)
                        .font(.system(size: 13)).foregroundStyle(Color.white.opacity(0.6))
                }
                .frame(maxWidth: .infinity)
                .padding(.bottom, 14)
            }
            if player.sleepAt != nil || player.sleepChapterEnd {
                MusicSheetGroup552 {
                    MusicSheetRow552(title: "关闭定时", icon: "moon.zzz") {
                        player.setSleep(minutes: nil)
                        onClose()
                    }
                }
            }
            // 时间格：5/10/15/30/45/60/90/自定义
            let cols = Array(repeating: GridItem(.flexible(), spacing: 8), count: 4)
            LazyVGrid(columns: cols, spacing: 8) {
                ForEach([5, 10, 15, 30, 45, 60, 90], id: \.self) { m in
                    minuteCell555(m)
                }
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        custom555.toggle()
                    }
                } label: {
                    VStack(spacing: 2) {
                        Text("…").font(.system(size: 20, weight: .semibold))
                        Text("自定义").font(.system(size: 12))
                            .foregroundStyle(Color.white.opacity(0.6))
                    }
                    .foregroundStyle(Color.white)
                    .frame(maxWidth: .infinity)
                    .frame(height: 64)
                    .background {
                        MusicGlassSurface(shape: RoundedRectangle(cornerRadius: 16, style: .continuous),
                                          tint: Color.white.opacity(custom555 ? 0.22 : 0.10), clear: true)
                    }
                    .overlay {
                        RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .stroke(Color.white.opacity(0.14), lineWidth: 0.5)
                    }
                    .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
                }
                .buttonStyle(.plain)
            }
            .padding(.bottom, 10)
            if custom555 {
                MusicSheetGroup552 {
                    HStack(spacing: 12) {
                        Button { customMinutes555 = max(1, customMinutes555 - 5) } label: {
                            Image(systemName: "minus.circle").font(.system(size: 22))
                        }
                        .buttonStyle(.plain)
                        Text("\(customMinutes555) 分钟")
                            .font(.system(size: 17, weight: .semibold)).monospacedDigit()
                            .frame(maxWidth: .infinity)
                        Button { customMinutes555 = min(600, customMinutes555 + 5) } label: {
                            Image(systemName: "plus.circle").font(.system(size: 22))
                        }
                        .buttonStyle(.plain)
                        Button("开始") {
                            player.setSleep(minutes: customMinutes555)
                            onClose()
                        }
                        .font(.system(size: 15, weight: .semibold))
                        .padding(.horizontal, 16).padding(.vertical, 8)
                        .background { Capsule().fill(Color.white.opacity(0.2)) }
                        .buttonStyle(.plain)
                    }
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 16)
                    .frame(height: 56)
                }
            }
            MusicSheetGroup552(last: true) {
                MusicSheetRow552(title: "播完本集停止", icon: "text.badge.checkmark",
                                 value: chapterRemaining > 0
                                     ? "剩 \(max(1, Int(chapterRemaining / 60))) 分钟" : "") {
                    player.setSleep(minutes: nil, chapterEnd: true, chapters: 1)
                    onClose()
                }
                MusicSheetSep552()
                MusicSheetRow552(title: "播完 2 集停止", icon: "text.badge.checkmark",
                                 chevron: true) {
                    player.setSleep(minutes: nil, chapterEnd: true, chapters: 2)
                    onClose()
                }
            }
        }
    }

    private func minuteCell555(_ m: Int) -> some View {
        let on = player.sleepAt.map { abs($0.timeIntervalSinceNow - Double(m) * 60) < 30 } ?? false
        return Button {
            player.setSleep(minutes: m)
            onClose()
        } label: {
            VStack(spacing: 2) {
                Text("\(m)").font(.system(size: 20, weight: .semibold)).monospacedDigit()
                Text("分钟").font(.system(size: 12))
                    .foregroundStyle(Color.white.opacity(0.6))
            }
            .foregroundStyle(Color.white)
            .frame(maxWidth: .infinity)
            .frame(height: 64)
            .background {
                MusicGlassSurface(shape: RoundedRectangle(cornerRadius: 16, style: .continuous),
                                  tint: Color.white.opacity(on ? 0.28 : 0.10), clear: true)
            }
            .overlay {
                RoundedRectangle(cornerRadius: 16, style: .continuous)
                    .stroke(Color.white.opacity(on ? 0.5 : 0.14), lineWidth: 0.5)
            }
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
    }

    private var countdownText555: String {
        if let end = player.sleepAt {
            let s = max(0, Int(end.timeIntervalSinceNow))
            return String(format: "%d:%02d", s / 60, s % 60)
        }
        if player.sleepChapterEnd {
            return player.sleepChaptersLeft > 1 ? "播完 2 集" : "播完本集"
        }
        return "--:--"
    }

    private var countdownSub555: String {
        if let end = player.sleepAt {
            let f = DateFormatter()
            f.dateFormat = "HH:mm"
            return "后停止播放 · \(f.string(from: end))"
        }
        if player.sleepChapterEnd {
            return chapterRemaining > 0
                ? "本集还剩 \(max(1, Int(chapterRemaining / 60))) 分钟" : "到集尾停止播放"
        }
        return "选一个时间开始"
    }
}

// MARK: - 目录（HTML 5：当前集进度 + 剩余，倒序）

struct TocSheet555: View {
    var book: MusicAlbum
    var onClose: () -> Void

    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var resume = MusicResume.shared
    @State private var reversed555 = false

    var body: some View {
        let st = BookStats.listened(book)
        let multiVol = Set(book.tracks.compactMap(\.disc)).count > 1
        let order: [Int] = reversed555
            ? Array(book.tracks.indices.reversed())
            : Array(book.tracks.indices)
        MusicSheet552(tint: AudiobookSheet555.tint, onClose: onClose) {
            HStack(spacing: 12) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("目录").font(.system(size: 17, weight: .semibold))
                    Text("\(book.title) · \(book.tracks.count) 集 · 已听 "
                         + BookStats.percentText(st.fraction))
                        .font(.system(size: 13)).foregroundStyle(Color.white.opacity(0.6))
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
                Spacer(minLength: 8)
                Button("完成") { onClose() }
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 16).padding(.vertical, 8)
                    .background { Capsule().fill(Color.white.opacity(0.16)) }
                    .buttonStyle(.plain)
            }
            .padding(.horizontal, 4).padding(.bottom, 12)
            HStack(spacing: 8) {
                if multiVol, let first = book.tracks.first(where: { $0.id == player.current?.id }) ?? book.tracks.first {
                    Text(first.disc.map { "第 \($0) 季" } ?? "全部集数")
                        .font(.system(size: 13, weight: .semibold))
                        .padding(.horizontal, 14).padding(.vertical, 7)
                        .background { Capsule().fill(Color.white.opacity(0.2)) }
                }
                Spacer(minLength: 0)
                Button {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        reversed555.toggle()
                    }
                } label: {
                    HStack(spacing: 4) {
                        Image(systemName: "arrow.up.arrow.down").font(.system(size: 12))
                        Text(reversed555 ? "正序" : "倒序").font(.system(size: 13))
                    }
                    .foregroundStyle(Color.white.opacity(0.85))
                    .padding(.horizontal, 14).padding(.vertical, 7)
                    .background { Capsule().fill(Color.white.opacity(0.12)) }
                    .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
            .padding(.bottom, 10)
            ScrollViewReader { proxy in
                MusicSheetGroup552(last: true) {
                    LazyVStack(spacing: 0) {
                        ForEach(Array(order.enumerated()), id: \.element) { pos, i in
                            if pos > 0 { MusicSheetSep552() }
                            tocRow555(i)
                                .id(book.tracks[i].id)
                        }
                    }
                }
                .onAppear {
                    if let id = player.current?.id,
                       book.tracks.contains(where: { $0.id == id }) {
                        proxy.scrollTo(id, anchor: .center)
                    }
                }
            }
        }
    }

    @ViewBuilder private func tocRow555(_ i: Int) -> some View {
        let t = book.tracks[i]
        let isCur = player.current?.id == t.id
        let done = resume.finished(t.id)
        let prog = resume.progress(t.id)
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
                    if isCur {
                        Image(systemName: player.playing ? "speaker.wave.2.fill" : "pause.fill")
                            .foregroundStyle(Color.white)
                    } else if done {
                        Image(systemName: "checkmark.circle.fill")
                            .foregroundStyle(Color.white.opacity(0.55))
                    } else {
                        Text("\(i + 1)").foregroundStyle(Color.white.opacity(0.55))
                    }
                }
                .font(.system(size: 14)).monospacedDigit()
                .frame(width: 30)
                VStack(alignment: .leading, spacing: 4) {
                    Text(t.title)
                        .font(.system(size: 15, weight: isCur ? .semibold : .regular))
                        .foregroundStyle(done && !isCur ? Color.white.opacity(0.55) : Color.white)
                        .lineLimit(2)
                        .frame(maxWidth: .infinity, alignment: .leading)
                    if isCur {
                        // 当前集进度条（实时位置）+ 剩余时间
                        MusicClockView { e in
                            let dur = max(player.duration, 1)
                            let frac = min(1, max(0, e / dur))
                            VStack(alignment: .leading, spacing: 3) {
                                GeometryReader { g in
                                    ZStack(alignment: .leading) {
                                        Capsule().fill(Color.white.opacity(0.2))
                                        Capsule().fill(Color.white)
                                            .frame(width: g.size.width * frac)
                                    }
                                }
                                .frame(height: 3)
                                Text("剩 " + MusicTime.text(max(0, player.duration - e)))
                                    .font(.system(size: 12)).monospacedDigit()
                                    .foregroundStyle(Color.white.opacity(0.65))
                            }
                        }
                    } else if let p = prog, !done, p > 0.01, let d = t.duration, d > 0 {
                        Text("剩 " + MusicTime.text(d * (1 - p)))
                            .font(.system(size: 12)).monospacedDigit()
                            .foregroundStyle(Color.white.opacity(0.55))
                    }
                }
                Spacer(minLength: 8)
                if !isCur {
                    if done {
                        Text("已听完").font(.system(size: 12))
                            .foregroundStyle(Color.white.opacity(0.45))
                    } else if prog == nil || (prog ?? 0) <= 0.01 {
                        VStack(alignment: .trailing, spacing: 2) {
                            Text("未开始").font(.system(size: 12))
                                .foregroundStyle(Color.white.opacity(0.45))
                            if let d = t.duration, d > 0 {
                                Text(MusicTime.text(d)).font(.system(size: 12)).monospacedDigit()
                                    .foregroundStyle(Color.white.opacity(0.45))
                            }
                        }
                    } else if let d = t.duration, d > 0 {
                        Text(MusicTime.text(d)).font(.system(size: 12)).monospacedDigit()
                            .foregroundStyle(Color.white.opacity(0.45))
                    }
                }
            }
            .padding(.horizontal, 16)
            .padding(.vertical, 10)
            .frame(minHeight: 52)
            .background {
                if isCur {
                    RoundedRectangle(cornerRadius: 12, style: .continuous)
                        .fill(Color.white.opacity(0.14))
                        .padding(.horizontal, 6)
                }
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
