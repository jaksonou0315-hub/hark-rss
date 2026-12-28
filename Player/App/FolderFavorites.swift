import SwiftUI

/// Folders inside drives the user starred; the 文件源 tab shows only these.
struct FavoriteFolder: Codable, Identifiable, Hashable {
    var id: String { sourceId.uuidString + ":" + (dir?.id ?? "__root__") }
    var sourceId: UUID
    var dir: RemoteFile?
    var title: String
    var added = Date()
}

@MainActor
final class FolderFavorites: ObservableObject {
    static let shared = FolderFavorites()
    @Published private(set) var items: [FavoriteFolder] = []
    private let key = "folderFavorites.v1"

    private init() {
        if let d = UserDefaults.standard.data(forKey: key), let v = try? JSONDecoder().decode([FavoriteFolder].self, from: d) { items = v }
    }
    private func save() {
        if let d = try? JSONEncoder().encode(items) { UserDefaults.standard.set(d, forKey: key) }
    }
    private func fid(_ s: MediaSource, _ d: RemoteFile?) -> String { s.id.uuidString + ":" + (d?.id ?? "__root__") }

    /// 1.23.40：名字是「音乐」「有声书」的文件夹，收藏时放进音乐库（文件源 › 音乐），不进影视媒体库
    /// 926 影视词守卫：名字带电影/电视剧等影视词的文件夹是影视，不按名迁走
    /// （小说改编电视剧/漫画改编电影/音乐电影以前会被 923 迁去阅读/音乐）
    nonisolated static func filmGuard926(_ name: String?) -> Bool {
        guard let raw = name?.lowercased() else { return false }
        return ["电影", "电视剧", "剧集", "影视", "影片", "综艺", "纪录片", "movie", "film", "演唱会"].contains { raw.contains($0) }
    }
    nonisolated static func musicKind(_ name: String?) -> MusicKind? {
        guard let raw = name?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if filmGuard926(raw) { return nil }   // 926
        let n = raw.lowercased()
        if n.contains("有声书") || n.contains("有声小说") || n.contains("广播剧") || n.contains("audio drama") || n.contains("audiobook") || n.contains("audio book") { return .audiobook }
        if n.contains("音乐剧") || n.contains("musical") { return nil }
        // 923 播客/环境音/歌单文件夹以前没按名归类，会误落影视
        if n.contains("播客") || n.contains("podcast") { return .podcast }
        if n.contains("环境音") || n.contains("白噪音") || n.contains("ambient") { return .ambient }
        if n.contains("音乐") || n.contains("music") || n.contains("歌单") { return .music }
        return nil
    }
    /// 923 名字是「漫画」「小说」等的文件夹，收藏时进阅读库（文件源 › 阅读），不进影视。
    /// 以前只有音乐有按名归类（musicKind），阅读没有，漫画/小说星标后落影视、胶囊里还选不到阅读。
    /// 有声小说/有声书先被 musicKind 判走（toggle 里音乐优先），这里不抢。
    nonisolated static func readKind923(_ name: String?) -> ReadKind? {
        guard let raw = name?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        if filmGuard926(raw) { return nil }   // 926 小说改编电视剧/漫画改编电影不迁阅读
        let n = raw.lowercased()
        if n.contains("有声") || n.contains("audiobook") { return nil }
        if n.contains("漫画") || n.contains("manga") || n.contains("manhua") || n.contains("manhwa") || n.contains("comic") { return .comic }
        if n.contains("小说") || n.contains("电子书") || n.contains("ebook") || n.contains("e-book") || n.contains("图书") { return .ebook }
        return nil
    }
    /// 923 内容判定（异步探一层+子目录一层）：快照只存目录/视频/字幕，看不到 cbz/epub，
    /// 所以直接 list 文件夹数扩展名。以阅读格式为主且没有音视频才判阅读，不猜。
    private var probed923 = Set<String>()
    func probeContent923(_ s: MediaSource, _ d: RemoteFile) {
        let k = fid(s, d)
        guard !probed923.contains(k) else { return }
        // 只探已扫过且快照里没有视频的文件夹（误落影视的阅读文件夹正是扫不到片的那种），
        // 不对每个影视收藏都发网络请求，防网盘风控；没快照的等扫过再说
        guard !Self.filmGuard926(d.name), let snap = ScanCenter.shared.db(s.id)[SnapshotDB.key(d)],   // 926 影视词文件夹不探不迁
              !snap.children.contains(where: { $0.isVideo }) else { return }
        probed923.insert(k)
        Task { @MainActor in
            guard let list = try? await SourceStore.shared.provider(for: s).list(d) else { return }
            var files = list.filter { !$0.isDir }
            // 顶层只有子文件夹（如 漫画/作品名/…）：再探前几个子目录
            if files.isEmpty {
                for sub in list.filter(\.isDir).prefix(6) {
                    if let l = try? await SourceStore.shared.provider(for: s).list(sub) {
                        files += l.filter { !$0.isDir }
                    }
                }
            }
            var comic = 0, ebook = 0, av = 0, strong926 = 0
            for c in files {
                if c.isVideo || c.isAudio { av += 1; continue }
                switch c.ext {
                case "cbz", "cbr": comic += 1; strong926 += 1
                case "zip", "rar": comic += 1
                case "epub", "kepub": ebook += 1; strong926 += 1
                case "txt", "pdf": ebook += 1
                default: break
                }
            }
            let readable = comic + ebook
            // 926 单个 zip/txt 不构成阅读证据（备份/说明文件误迁删影视条目）：
            // 须有 cbz/epub 强格式，或阅读文件至少 3 个且占多数
            guard av == 0, strong926 > 0 || readable >= 3, readable * 2 >= files.count,
                  !manualKind923(s, d), Self.musicKind(d.name) == nil,
                  ReadingStore.shared.folderKind(s, d) == nil else { return }
            _ = ReadingStore.shared.add(source: s, dir: d, kind: comic >= ebook ? .comic : .ebook)
            if let f = items.first(where: { $0.id == k }) { remove(f) }
        }
    }
    /// 923 用户手动选过的类型（胶囊显式设置或影视规则）优先于自动归类，迁移时不抢
    @MainActor func manualKind923(_ s: MediaSource, _ d: RemoteFile) -> Bool {
        if Self.manualVideoMark926(s.id, d.id) { return true }
        // 926 手动类型存的是名字路径（coverPath 或 /名字），扫描/迁移拿 dir.path 查：
        // 123 等网盘 path 是数字 id 对不上名字，手动设影视守不住被迁回。
        // 多键全查（名字路径/coverPath/dir.path）+ effective 继承 + FolderRules effective。
        var paths = ["/" + d.name, d.path]
        if let cp = coverPath(s, d) { paths.append(cp) }
        for path in paths where !path.isEmpty {
            if FolderKindStore.shared.effective(FolderRef(sourceID: s.id.uuidString, path: path)).kind != .auto { return true }
            if FolderRules.effective(s.id, path)?.type != nil { return true }
        }
        return false
    }
    // 926 显式影视标记（source+dir.id 键）：选择目录勾影视/胶囊选影视/长按加媒体库/
    // 星标进影视都写它。原这些路不写标记，下次打开文件源 migrate 按名迁回阅读删数据。
    nonisolated static func manualVideoMark926(_ sid: UUID, _ dirId: String) -> Bool {
        ((UserDefaults.standard.dictionary(forKey: "manualVideo926") as? [String: Bool]) ?? [:])[sid.uuidString + "|" + dirId] == true
    }
    nonisolated static func setManualVideo926(_ sid: UUID, _ dirId: String, _ on: Bool) {
        var d = (UserDefaults.standard.dictionary(forKey: "manualVideo926") as? [String: Bool]) ?? [:]
        d[sid.uuidString + "|" + dirId] = on ? true : nil
        UserDefaults.standard.set(d, forKey: "manualVideo926")
    }
    /// 926 手动设成影视类型（任一键）——扫描/过滤时照扫、不误杀
    @MainActor func manualVideo926(_ s: MediaSource, _ d: RemoteFile) -> Bool {
        if Self.manualVideoMark926(s.id, d.id) { return true }
        var paths = ["/" + d.name, d.path]
        if let cp = coverPath(s, d) { paths.append(cp) }
        for path in paths where !path.isEmpty {
            if FolderKindStore.shared.effective(FolderRef(sourceID: s.id.uuidString, path: path)).kind.library == .video { return true }
            if FolderRules.effective(s.id, path)?.type != nil { return true }
        }
        return false
    }
    func contains(_ s: MediaSource, _ d: RemoteFile?, music: Bool = false) -> Bool {
        // 926 手动设过类型的不按名改道（手动改回影视后星标状态按影视收藏算）
        if let d, manualKind923(s, d) { return items.contains { $0.id == fid(s, d) } || MusicStore.shared.contains(s, d) || ReadingStore.shared.folderKind(s, d) != nil }
        if music || MusicStore.shared.contains(s, d) && d != nil { return MusicStore.shared.contains(s, d) }
        if let d, Self.musicKind(d.name) != nil { return MusicStore.shared.contains(s, d) }
        if let d, Self.readKind923(d.name) != nil { return ReadingStore.shared.folderKind(s, d) != nil }
        return items.contains { $0.id == fid(s, d) }
    }
    /// 返回提示文字
    @discardableResult
    func toggle(_ s: MediaSource, _ d: RemoteFile?, music: Bool = false) -> String {
        // 1.23.46：在音乐里浏览时、或这个文件夹已经在音乐库里，收藏只作用于音乐库，不加进影视媒体库
        if music || (d != nil && MusicStore.shared.contains(s, d)) {
            let ms = MusicStore.shared
            if let f = MusicStore.folder(s.id, d) { ms.removeFolder(f); return "已从音乐库移除" }
            return ms.addFolder(source: s, dir: d, kind: d.flatMap { Self.musicKind($0.name) } ?? .music) + "，在 文件源 › 音乐"
        }
        if let d, !manualKind923(s, d), let k = Self.musicKind(d.name) {   // 926 手动类型优先不按名改道
            if items.contains(where: { $0.id == fid(s, d) }) { items.removeAll { $0.id == fid(s, d) }; unlink(s.id, d); save() }
            let ms = MusicStore.shared
            if let f = MusicStore.folder(s.id, d) { ms.removeFolder(f); return "已从音乐库移除" }
            return ms.addFolder(source: s, dir: d, kind: k) + "，在 文件源 › 音乐"
        }
        // 923 漫画/小说等阅读文件夹：星标进阅读库，不进影视媒体库
        if let d, !manualKind923(s, d), let rk = Self.readKind923(d.name) {   // 926 手动类型优先
            if ReadingStore.shared.folderKind(s, d) != nil {
                return ReadingStore.shared.setFolderKind(source: s, dir: d, kind: nil) ?? "已从阅读库移除"
            }
            if items.contains(where: { $0.id == fid(s, d) }) { items.removeAll { $0.id == fid(s, d) }; unlink(s.id, d); save() }
            return ReadingStore.shared.add(source: s, dir: d, kind: rk) + "，在 文件源 › 阅读"
        }
        if items.contains(where: { $0.id == fid(s, d) }) { items.removeAll { $0.id == fid(s, d) }; unlink(s.id, d); save(); return "已取消收藏，并从媒体库移除" }
        else {
            ReadChannel.leaveReading(s, d)     // 1.23.190 收藏到影视 = 移出阅读库
            restoreSub(fid(s, d))
            if let d { Self.setManualVideo926(s.id, d.id, true) }   // 926 星标进影视写显式标记不被迁回
            items.append(FavoriteFolder(sourceId: s.id, dir: d, title: d?.name ?? s.name))
            // A new favourite also goes into the media library and gets scanned right away (only the new folder).
            // 1.23.46：收藏整个网盘（根目录）不再自动把全盘加进影视媒体库并扫描（之前误触会扫全盘）
            if !s.kind.isMediaServer, let d { LibraryStore.shared.addFolder(source: s, dir: d) }
        }
        save()
        if d == nil { return "已收藏这个网盘（整盘不会自动加进影视媒体库扫描）" }
        return "已收藏，正在扫描到媒体库"
    }
    /// 以前收藏到影视里的「音乐」「有声书」文件夹，挪到音乐库，并从影视媒体库移除
    func migrateMusic(_ store: SourceStore) {
        for f in items {
            guard let d = f.dir, let k = Self.musicKind(d.name), let s = store.source(f.sourceId),
                  !manualKind923(s, d) else { continue }   // 923 手动选过类型的不抢
            if !MusicStore.shared.contains(s, d) { MusicStore.shared.addFolder(source: s, dir: d, kind: k) }
            remove(f)
        }
    }
    /// 1.23.190 以前（1.23.189）设成漫画 / 电子书的文件夹还留在影视收藏里：移出影视收藏和媒体库，只留在阅读库
    /// 923 扩：名字是漫画/小说等、或内容以阅读格式为主的已存影视收藏（截图的 123云盘「漫画」「小说」），
    /// 下次打开文件源自动迁到阅读库扫描，星标在阅读分段保留；手动选过类型的不动。
    func migrateReading(_ store: SourceStore) {
        for f in items {
            guard let d = f.dir else { continue }
            if ReadDirs.contains(f.sourceId, d.id) { remove(f); continue }
            guard let s = store.source(f.sourceId), !manualKind923(s, d),
                  Self.musicKind(d.name) == nil else { continue }
            guard let rk = Self.readKind923(d.name) else { probeContent923(s, d); continue }
            // add 内部 leaveOthers 移出影视收藏+媒体库+音乐库，星标转到阅读分段
            _ = ReadingStore.shared.add(source: s, dir: d, kind: rk)
            if items.contains(where: { $0.id == f.id }) { remove(f) }
        }
        let lib = LibraryStore.shared
        for f in lib.folders where f.dir.isDir && f.dir.meta["root"] != "1" && ReadDirs.contains(f.sourceId, f.dir.id) { lib.removeFolder(f) }
        // 923 直接加进媒体库（不在收藏里）的漫画/小说文件夹同样迁阅读
        for f in lib.folders where f.dir.isDir && f.dir.meta["root"] != "1" && !ReadDirs.contains(f.sourceId, f.dir.id) {
            guard let s = store.source(f.sourceId), !manualKind923(s, f.dir),
                  Self.musicKind(f.dir.name) == nil else { continue }
            guard let rk = Self.readKind923(f.dir.name) else { probeContent923(s, f.dir); continue }
            _ = ReadingStore.shared.add(source: s, dir: f.dir, kind: rk)
        }
    }
    /// 多设备同步: favourites another device made on this drive (no scan: their films come with the snapshot).
    func adoptSynced(_ favs: [FavoriteFolder]) {
        let have = Set(items.map(\.id))
        var add: [FavoriteFolder] = []
        for f in favs where !have.contains(f.id) {
            // 926 同步来的音乐/阅读收藏转进对应库，不再静默丢弃；手动影视标记的照影视收
            if let d = f.dir, !Self.manualVideoMark926(f.sourceId, d.id), let s = SourceStore.shared.source(f.sourceId) {
                if let mk = Self.musicKind(d.name) { _ = MusicStore.shared.addFolder(source: s, dir: d, kind: mk); continue }
                if let rk = Self.readKind923(d.name) { _ = ReadingStore.shared.add(source: s, dir: d, kind: rk); continue }
                if isReadingFav(f) { continue }
            }
            add.append(f)
        }
        guard !add.isEmpty else { return }
        items += add
        save()
    }
    func isReadingFav(_ f: FavoriteFolder) -> Bool { f.dir.map { ReadDirs.contains(f.sourceId, $0.id) } ?? false }
    /// 875E iCloud 墓碑应用：按源+目录删收藏（dirId "__root__" 为整盘）
    func removeSynced875(sourceId: UUID, dirId: String) {
        let before = items.count
        items.removeAll { f in
            guard f.sourceId == sourceId else { return false }
            if dirId == "__root__" { return f.dir == nil || f.dir?.meta["root"] == "1" }
            return f.dir?.id == dirId
        }
        if items.count != before { save() }
    }
    func remove(_ f: FavoriteFolder) { items.removeAll { $0.id == f.id }; unlink(f.sourceId, f.dir); save() }
    /// 取消收藏 also takes that folder (and its films) out of the media library.
    private func unlink(_ sid: UUID, _ d: RemoteFile?) {
        let lib = LibraryStore.shared
        for f in lib.folders where f.sourceId == sid && (d.map { f.dir.id == $0.id } ?? (f.dir.meta["root"] == "1")) {
            lib.removeFolder(f)
        }
    }
    // MARK: 子文件夹: inside a favourite every sub-folder shows a filled star; tapping it takes just that sub-folder out.
    /// covered sub-folder fid → its name path ("/整理好/短剧"), filled in while browsing (in memory)
    private var covered: [String: String] = [:]
    /// sub-folders taken out (persisted): fid → the library file ids hidden for it
    private var removedSubs: [String: [String]] = (UserDefaults.standard.dictionary(forKey: "folderFavorites.removedSubs") as? [String: [String]]) ?? [:]
    private func saveRemoved() { UserDefaults.standard.set(removedSubs, forKey: "folderFavorites.removedSubs") }

    /// name path of a folder that is a favourite or sits inside one (nil = not covered)
    func coverPath(_ s: MediaSource, _ d: RemoteFile?) -> String? {
        let k = fid(s, d)
        if let d, ReadDirs.contains(s.id, d.id) { return nil }      // 1.23.190 阅读文件夹不算影视收藏，子文件夹也不继承
        if let f = items.first(where: { $0.id == k }) { return "/" + (d?.name ?? f.title).trimmingCharacters(in: CharacterSet(charactersIn: "/")) }
        if removedSubs[k] != nil { return nil }
        return covered[k]
    }
    /// called by a folder listing: its sub-folders inherit the star
    func cover(_ s: MediaSource, parent: RemoteFile?, kids: [RemoteFile]) {
        guard let base = coverPath(s, parent) else { return }
        for k in kids where k.isDir { let id = fid(s, k); if removedSubs[id] == nil { covered[id] = base + "/" + k.name } }
    }
    func isInherited(_ s: MediaSource, _ d: RemoteFile) -> Bool { !contains(s, d) && coverPath(s, d) != nil }
    func removeSub(_ s: MediaSource, _ d: RemoteFile) {
        let k = fid(s, d)
        guard let np = covered[k] else { return }
        removedSubs[k] = LibraryStore.shared.removeFiles(source: s.id, under: np)
        covered[k] = nil
        saveRemoved()
        objectWillChange.send()
    }
    /// favouriting a sub-folder that was taken out brings its files back
    private func restoreSub(_ k: String) {
        guard let ids = removedSubs.removeValue(forKey: k) else { return }
        LibraryStore.shared.unexclude(ids)
        saveRemoved()
    }

    /// 1.23.47 选择目录：直接设为影视收藏 / 取消（不走名字判断音乐）
    func setVideo(_ s: MediaSource, _ d: RemoteFile, on: Bool) {
        let k = fid(s, d)
        if on {
            ReadChannel.leaveReading(s, d)     // 1.23.190
            guard !items.contains(where: { $0.id == k }) else { return }
            restoreSub(k)
            items.append(FavoriteFolder(sourceId: s.id, dir: d, title: d.name))
            save()
            if !s.kind.isMediaServer { LibraryStore.shared.addFolder(source: s, dir: d) }
        } else if items.contains(where: { $0.id == k }) {
            items.removeAll { $0.id == k }; unlink(s.id, d); save()
        }
    }
    func move(from: IndexSet, to: Int) { items.move(fromOffsets: from, toOffset: to); save() }
    func purge(source: UUID) { items.removeAll { $0.sourceId == source }; save() }
}

enum SourceRoute: Hashable { case manage, addList, added }

/// 文件源 tab: starred folders only.
struct FavoriteSourcesView: View {
    /// 816 来源页内嵌：去掉自带 NavigationStack，挂来源页栈（内部功能不变）
    var embedded816 = false
    /// 816 内嵌时来源页栈路径绑定，内部推入（浏览/管理）走同一栈
    var hubPath816: Binding<NavigationPath>? = nil
    private var effectivePath816: Binding<NavigationPath> {
        Binding(get: { hubPath816?.wrappedValue ?? path },
                set: { if let h = hubPath816 { h.wrappedValue = $0 } else { path = $0 } })
    }
    @EnvironmentObject var store: SourceStore
    @ObservedObject private var favs = FolderFavorites.shared
    @ObservedObject private var addCenter705 = AddResultCenter705.shared   // 705 添加成功/重复 toast
    @ObservedObject private var sourceHub820 = SourceHubState816.shared   // 820 H9 添加来源请求状态驱动消费
    @State private var path = NavigationPath()
    @State private var editing: MediaSource?
    @EnvironmentObject var library: LibraryStore
    @State private var toast: String?
    @State private var editItem: LibraryItem?
    @State private var pickList: [LibraryItem] = []
    @State private var showPick = false
    /// 0 影视（收藏的文件夹）/ 1 音乐（音乐库文件夹）/ 2 阅读（阅读库文件夹）
    @AppStorage("sources.section") private var section = 0
    /// 1.23.60：右下角 ＋ 弹出「添加来源」玻璃面板
    @State private var showAddSheet = false
    @State private var pending859: AddSourceAction859?   // 859 添加来源弹窗意图
    @State private var pickLocal859 = false
    @State private var importing859 = false
    @State private var visible859 = false       // 881 本页在不在场（延时开选择器竞态判定）
    @State private var pendingPick859 = false   // 881 选择器待开：页不在场/弹窗没关净就等下次机会
    @State private var pendingRemove711: FavoriteFolder?   // 711 黄星移除先确认
    @ObservedObject private var music931 = MusicStore.shared
    @ObservedObject private var books931 = MusicStore.books
    @ObservedObject private var reading931 = ReadingStore.shared
    @ObservedObject private var fsync933 = FSyncBridge890.shared.engine   // 933 同步忙/失败在文件源页也可见
    @State private var rescanBusy931: Int?   // 931 正在全部重扫的分段，防重复点叠任务

    /// 1.23.158：按网盘（文件源）分组，组内保持收藏顺序；值是 favs.items 的下标
    private var favGroups: [(UUID, [Int])] {
        var order: [UUID] = []; var m: [UUID: [Int]] = [:]
        for (i, f) in favs.items.enumerated() where store.source(f.sourceId) != nil && !favs.isReadingFav(f) {
            if m[f.sourceId] == nil { order.append(f.sourceId) }
            m[f.sourceId, default: []].append(i)
        }
        return order.map { ($0, m[$0]!) }
    }

    @ViewBuilder private func favRow(_ f: FavoriteFolder, showPath: Bool = false) -> some View {
        if let s = store.source(f.sourceId) {
            NavigationLink(value: BrowseTarget(source: s, dir: f.dir)) {
                HStack(spacing: S750(14)) {
                    SourceIconTile759(symbol: "folder.fill", tint: driveTint761(s.kind))
                    SourceRowText759(title: f.title, subtitle: showPath ? (f.dir?.path ?? "收藏文件夹") : "收藏文件夹")
                    Spacer(minLength: S750(8))
                    FolderKindPill(folder: FolderRef(sourceID: s.id.uuidString, path: favs.coverPath(s, f.dir) ?? "/" + f.title),
                                   scope: .video, title: "\(s.name) / \(f.title)", owners: FolderRules.brands.map(\.name), source: s, dir: f.dir) { msg, _ in toast = msg }
                    Button { pendingRemove711 = f } label: { SourceStar759() }
                    .buttonStyle(.borderless).accessibilityLabel("取消收藏").hit44(3)
                }
                .padding(.leading, S750(16)).padding(.trailing, S750(8))
                .frame(height: S750(56)).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .lockedContextMenu {
              Section {
                Button {
                    toast = "正在重新扫描 \(f.title)…"
                    Task { toast = await library.rescanDir(source: s, dir: f.dir) }   // 933 真实结果，不假报完成
                } label: { Label("重新扫描", systemImage: "arrow.clockwise") }
                Button {
                    toast = "正在只扫新增 \(f.title)…"
                    Task { toast = await library.rescanDir(source: s, dir: f.dir, newOnly: true) }
                } label: { Label("只扫新增文件", systemImage: "plus.magnifyingglass") }
                ReadingAddMenu(source: s, dir: f.dir) { toast = $0 }
              }
              Section {
                Button(role: .destructive) { pendingRemove711 = f } label: { Label("取消收藏", systemImage: "star.slash") }
              }
            }
        }
    }

    // 704 胶囊分段（影视/音乐/阅读）
    private var capsuleTabs704: some View {
        HStack(spacing: S750(4)) {
            ForEach([(0, "影视"), (1, "音乐"), (2, "阅读")], id: \.0) { t in
                Button { withAnimation(.easeInOut(duration: 0.25)) { section = t.0 } } label: {
                    Text(t.1).font(.system(size: S750(15), weight: section == t.0 ? .semibold : .regular))
                        .foregroundStyle(section == t.0 ? SourceInk759.primary : SourceInk759.secondary)   // 761 白选中胶囊深字
                        .frame(maxWidth: .infinity).frame(height: S750(36))
                        .background {
                            if section == t.0 {
                                Capsule().fill(Color.white)
                                    .shadow(color: .black.opacity(0.08), radius: S750(6), y: S750(2))
                            }
                        }
                        .contentShape(Capsule())
                }
                .buttonStyle(.plain)
            }
        }
        .padding(S750(4))
        .background(Capsule().fill(SourceInk759.segTrack))   // 761 分段轨道黑 5%
        .overlay(Capsule().strokeBorder(SourceInk759.cardLine, lineWidth: 1))
    }


    // 931 文件源三段「重新扫描全部」：分段胶囊正下方整行按钮，顺手可见不挤顶栏＋。
    // 各段只扫自己分类（924 隔离）：影视走 LibraryStore.scan(force) 强制重爬全部影视文件夹，
    // 音乐走两个 MusicStore rescanAll(.full)（音乐+有声书/播客/环境音），阅读走 ReadingStore.rescanAll 队列。
    private var rescanCount931: Int {
        switch section {
        case 1: return MusicStore.allFolders.count
        case 2: return reading931.folders.count
        // 941 影视计数 = 实际将扫集合（LibraryStore.scanOnce 同口径：
        // 已登记影视文件夹过滤掉音乐/阅读等非影视分类），不再数收藏夹
        default: return library.folders.filter { !ScanScope924.isNonVideo($0.sourceId, $0.dir) }.count
        }
    }
    /// 941 本按钮自己发起的重扫（排队/在扫）
    private var rescanOwnBusy941: Bool { rescanBusy931 == section }
    /// 941 其他入口正在扫本段（与本按钮区分：阅读可排队，影视/音乐等它扫完）
    private var rescanOtherBusy941: Bool {
        if rescanOwnBusy941 { return false }
        switch section {
        case 1: return music931.scanning != nil || books931.scanning != nil
        case 2: return reading931.status != nil
        default: return library.scanning || library.dirScan != nil
        }
    }
    private var rescanBusyNow931: Bool { rescanOwnBusy941 || rescanOtherBusy941 }
    private var rescanProgress931: String? {
        guard rescanBusyNow931 else { return nil }
        switch section {
        case 1: return "正在扫描 \(music931.scanning ?? books931.scanning ?? "")"
        case 2: return rescanOwnBusy941 ? (reading931.status ?? "已排队，前面扫完就轮到本次全部重扫")
                                        : "其他入口正在扫描：\(reading931.status ?? "")"
        default: return library.live.line ?? library.dirScan.map { "正在\($0)…" }
        }
    }
    private var rescanBar931: some View {
        VStack(alignment: .leading, spacing: S750(6)) {
            Button { rescanAll931() } label: {
                HStack(spacing: S750(8)) {
                    if rescanOwnBusy941 { ProgressView().controlSize(.small) }
                    else { Image(systemName: "arrow.triangle.2.circlepath").font(.system(size: S750(15), weight: .semibold)) }
                    Text(rescanOwnBusy941 ? "正在重新扫描全部…"
                         : (section == 2 && rescanOtherBusy941) ? "阅读正在扫描，点按排队全部重扫"
                         : "重新扫描全部\(["影视", "音乐", "阅读"][section])")
                        .font(.system(size: S750(15), weight: .semibold))
                    Spacer()
                    Text(rescanCount931 == 0 ? "还没有登记的文件夹" : "\(rescanCount931) 个文件夹")
                        .font(.system(size: S750(13))).foregroundStyle(SourceInk759.secondary)
                }
                .foregroundStyle(rescanOwnBusy941 || rescanCount931 == 0 ? SourceInk759.secondary : SourceInk759.primary)
                .padding(.horizontal, S750(16)).frame(height: S750(44))
                .background(Capsule().fill(SourceInk759.card))
                .overlay(Capsule().strokeBorder(SourceInk759.cardLine, lineWidth: 1))
                .contentShape(Capsule())
            }
            .buttonStyle(.plain)
            // 941 阅读他扫时可排队不禁用；影视/音乐他扫时禁用并在下方写明进度
            .disabled(rescanOwnBusy941 || rescanCount931 == 0 || (section != 2 && rescanOtherBusy941))
            if let line = rescanProgress931 {
                Text(line).font(.system(size: S750(13))).foregroundStyle(SourceInk759.secondary)
                    .lineLimit(1).padding(.horizontal, S750(16))
            }
        }
        .padding(.horizontal, S750(20)).padding(.top, S750(12))
    }
    private func rescanAll931() {
        // 941 本按钮已在排队/在扫不叠任务；阅读他扫可排队，影视/音乐他扫等扫完再点
        guard !rescanOwnBusy941, rescanCount931 > 0, section == 2 || !rescanOtherBusy941 else { return }
        let sec = section
        rescanBusy931 = sec
        Task {
            switch sec {
            case 1:
                await music931.rescanAll(.full)
                await books931.rescanAll(.full)
                // 933 两库结果都报，失败/排队不被「完成」盖掉
                toast = [music931.lastResult, books931.folders.isEmpty ? nil : books931.lastResult]
                    .compactMap { $0 }.joined(separator: "；")
                if toast?.isEmpty != false { toast = "音乐重新扫描已结束" }
            case 2:
                // 941 结果走 enqueueAndWait933 回调逐夹等真实结果，不再轮询 status
                // （轮询会错过快扫、也会把他扫的结束误认成本按钮的）；他扫中入队即排队，
                // 已在队列的夹等那次扫完也算数。快照后新增的文件夹不在本次内。
                let folders941 = reading931.folders
                if rescanOtherBusy941 || reading931.status != nil {
                    toast = "阅读正在扫描，本次全部重扫已排队（\(folders941.count) 个文件夹）"
                }
                let results941: [String] = await withTaskGroup(of: String.self) { group in
                    for f in folders941 {
                        group.addTask { await ReadingStore.shared.enqueueAndWait933(f) }
                    }
                    var out: [String] = []
                    for await r in group { out.append(r) }
                    return out
                }
                let failed941 = results941.filter {
                    $0.contains("失败") || $0.contains("已取消") || $0.contains("没有进入")
                }.count
                let partial941 = results941.filter { $0.contains("部分") }.count
                toast = "阅读重新扫描结束：完成 \(results941.count - failed941) 个文件夹"
                    + (partial941 > 0 ? "（\(partial941) 个部分没读到，已保留原有的书）" : "")
                    + (failed941 > 0 ? "，失败 \(failed941) 个" : "")
                    + "，共 \(reading931.books.count) 本"
            default:
                // 941 scan 忙时只排队就 return、文件源未恢复超时也 return：
                // 等本轮真跑完（scanning 落下且 lastScan 更新）才报真实结果，
                // 不拿旧 lastResult 假报完成；没真开始就明说
                let before941 = library.lastScan
                await library.scan(force: true, manual: true)
                while library.scanning || library.scanQueued933 {
                    try? await Task.sleep(nanoseconds: 500_000_000)
                }
                if library.lastScan != before941 {
                    toast = library.lastResult ?? "影视重新扫描完成"
                } else {
                    toast = "影视重新扫描没能开始：文件源还没恢复完成，稍后再试"
                }
            }
            if rescanBusy931 == sec { rescanBusy931 = nil }
        }
    }

    /// 881 延时开本地文件选择器：本页在场且没有弹窗占着才开，否则重试；
    /// 重试耗尽保留待开标记，onAppear/弹窗关闭时补开，不静默丢意图
    private func schedulePick859(_ attempt: Int) {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) {
            guard pendingPick859 else { return }
            if visible859, !showAddSheet, editing == nil {
                pendingPick859 = false
                pickLocal859 = true
            } else if attempt < 10 {
                schedulePick859(attempt + 1)
            }
        }
    }

    var body: some View {
        if embedded816 { content816 } else { NavigationStack(path: $path) { content816 } }
    }
    private var content816: some View {
            ZStack {
                SourceHomeBackground761(section: section) // 761 白底 + 分段淡光晕
                ScrollView {
                    VStack(alignment: .leading) {
                        // 824 标题「文件源」移顶部中间、＋移右上角与返回同行（系统顶栏 toolbar，
                        // 见下方 .toolbar）；原内容区大标题行+顶距64 删除，整体上移去顶部空白。
                        // 818 添加/管理入口保留在顶栏＋（已添加网盘页的＋仍不恢复）
                        capsuleTabs704.padding(.horizontal, S750(20)).padding(.top, S750(8))
                        rescanBar931
                        if fsync933.isSyncing || fsync933.errorMessage != nil {
                            HStack(spacing: S750(8)) {
                                if fsync933.isSyncing { ProgressView().controlSize(.small) }
                                Text(fsync933.errorMessage.map { "多设备同步出错：\($0)（设置 › 多设备同步可重新选择）" } ?? "多设备同步中…")
                                    .font(.system(size: S750(13)))
                                    .foregroundStyle(fsync933.errorMessage == nil ? SourceInk759.secondary : Color.red)
                                    .lineLimit(2)
                            }
                            .padding(.horizontal, S750(20)).padding(.top, S750(8))
                            .frame(maxWidth: .infinity, alignment: .leading)
                        }
                        if section == 1 {
                            MusicSourcesList() { toast = $0 }
                        } else if section == 2 {
                            // 835 漫画文件夹移回文件源 › 阅读，与电子书同列一起管理（kind nil=漫画+电子书全列）；
                            // 原「漫画文件夹在漫画主页『我的』里管理」提示指向已取消入口，删除
                            ReadingSourcesList(kind: nil) { toast = $0 }
                        } else if favGroups.isEmpty {
                            EmptyStateCard701(systemImage: "folder.badge.plus",
                                              title: "还没有收藏的文件夹",
                                              message: "点右上角 + 添加网盘或服务器，再收藏文件夹",
                                              actionTitle: "添加 / 管理网盘") { showAddSheet = true }
                                .padding(.top, 20)
                        } else {
                            ForEach(favGroups, id: \.0) { g in
                                if let src = store.source(g.0) {
                                    SourceSectionHeader759(title: src.name, count: g.1.count)
                                    SourceCard759 {
                                        ForEach(Array(g.1.enumerated()), id: \.element) { i, idx in
                                            if i > 0 { SourceDivider759() }
                                            favRow(favs.items[idx],
                                                   showPath: g.1.filter { favs.items[$0].title == favs.items[idx].title }.count > 1)
                                        }
                                    }
                                }
                            }
                        }
                        Color.clear.frame(height: S750(180))
                    }
                    .frame(maxWidth: 800).frame(maxWidth: .infinity)   // 829 iPad 宽上限统一800
                    .animation(.easeInOut(duration: 0.25), value: section)
                }
                .scrollIndicators(.hidden)
                if let t = toast {
                    VStack { Spacer(); Text(t).font(.footnote).padding(.horizontal, 16).padding(.vertical, 10).glass(in: Capsule()).padding(.bottom, 90) }
                        .task(id: t) { try? await Task.sleep(nanoseconds: 2_500_000_000); if toast == t { toast = nil } }
                }
            }
            // 705 添加成功/重复 toast：浏览/查看推入该来源根目录
            .addResultToast705(addCenter705.resultBinding711(mediaServer: false)) { r in
                if let id = r.sourceID, let s = store.source(id), !s.kind.isMediaServer {
                    effectivePath816.wrappedValue.append(BrowseTarget(source: s, dir: nil))
                }
            }
            .confirmationDialog("取消收藏「\(pendingRemove711?.title ?? "")」？",
                                isPresented: Binding(get: { pendingRemove711 != nil }, set: { if !$0 { pendingRemove711 = nil } }),
                                titleVisibility: .visible) {
                Button("取消收藏并从媒体库移除", role: .destructive) {
                    if let f = pendingRemove711 { favs.remove(f); toast = "已取消收藏，并从媒体库移除" }
                    pendingRemove711 = nil
                }
                Button("取消", role: .cancel) { pendingRemove711 = nil }
            } message: { Text("网盘里的文件不受影响，之后可以重新收藏。") }
            .onChange(of: addCenter705.browseRequest705) { _, id in
                // 只接网盘/文件服务器，影视服务器归服务器页（818 由来源页壳层消费，避免双栈同推）
                if let id, let s = store.source(id), !s.kind.isMediaServer {
                    effectivePath816.wrappedValue.append(BrowseTarget(source: s, dir: nil))
                    addCenter705.browseRequest705 = nil
                }
            }
            .onAppear {
                visible859 = true
                // 881 上次没开成的本地文件选择器，回页补开
                if pendingPick859 { schedulePick859(0) }
                // 818 请求在挂载前就已发出时 onChange 不触发，出现时补消费
                if let id = addCenter705.browseRequest705, let s = store.source(id),
                   !s.kind.isMediaServer {
                    effectivePath816.wrappedValue.append(BrowseTarget(source: s, dir: nil))
                    addCenter705.browseRequest705 = nil
                }
            }
            .onDisappear { visible859 = false }
            .onChange(of: showAddSheet) { _, open in
                // 881 添加弹窗关了且有待开选择器，补开（延时竞态兜底）
                if !open, pendingPick859 { schedulePick859(0) }
            }
            .sheet(item: $editItem) { EditInfoView(item: $0).environmentObject(library).sheetSize623(.large) }
            .confirmationDialog("选择要编辑匹配的影片", isPresented: $showPick, titleVisibility: .visible) {
                ForEach(pickList.prefix(15)) { it in Button(it.year.map { "\(it.title) (\($0))" } ?? it.title) { editItem = it } }
            }
            .toolbar(.automatic, for: .navigationBar)   // 824 顶栏常显：返回左、标题中、＋右同行
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .principal) {
                    Text("文件源").font(.system(size: S750(17), weight: .semibold))
                        .foregroundStyle(SourceInk759.primary)
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { showAddSheet = true } label: {
                        Image(systemName: "plus")
                            .font(.system(size: S750(18), weight: .semibold))
                            .foregroundStyle(SourceInk759.primary)
                            .frame(width: S750(44), height: S750(44))
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    .accessibilityLabel("添加或管理网盘")
                }
            }
            // 1.23.487 本栈 BrowseTarget 只在栈根注册这一份，子文件夹递归靠它（path 传给 FolderView 供智能文件夹 append）
            .navigationDestination(for: BrowseTarget.self) {
                FolderView(target: $0, path487: effectivePath816)
                    .onAppear { FavoritesNav.shared.enter() }
                    .onDisappear { FavoritesNav.shared.leave() }
            }
            .navigationDestination(for: SourceRoute.self) { r in
                switch r {
                case .manage: SourceManagerView(path: effectivePath816)
                case .addList: AddSourceListView(editing: $editing, path: effectivePath816)
                case .added: AddedSourcesView(editing: $editing)
                }
            }
            .task { favs.migrateMusic(store); favs.migrateReading(store) }
            .sheet(item: $editing) { SourceEditor(source: $0).sheetSize623(.large) }
            .onReceive(NotificationCenter.default.publisher(for: .showSourcesSection)) { n in
                // 1.23.48：星标旁选了类型 → 回到文件源首页对应分段（影视 / 音乐）
                if let sec = n.object as? Int { section = sec; effectivePath816.wrappedValue = embedded816 ? NavigationPath([SourceHubRoute816.files]) : NavigationPath() }
            }
            // 820 H9 状态驱动消费添加来源请求：请求在挂载前置位也不丢（task 首次即跑），
            // 深栈先退回文件源根、等 pop 落定再开面板；消费后清请求。
            // task 被取消（离页）则请求保留，回页再消费，不靠延时通知。
            .task(id: sourceHub820.pendingAddSource820) {
                guard embedded816, sourceHub820.pendingAddSource820 else { return }
                let wasDeep818 = effectivePath816.wrappedValue.count > 1
                if wasDeep818 {
                    effectivePath816.wrappedValue = NavigationPath([SourceHubRoute816.files])
                    try? await Task.sleep(nanoseconds: 450_000_000)
                    guard !Task.isCancelled, sourceHub820.pendingAddSource820 else { return }
                }
                sourceHub820.pendingAddSource820 = false
                showAddSheet = true
            }
            .sheet(isPresented: $showAddSheet, onDismiss: {
                // 859 弹窗关闭后再打开选择器，fileImporter 只挂外层这一处
                // 881 延时竞态：0.35s 内用户重开弹窗/切页/推入子页时旧写法照样置位，
                // 选择器呈现冲突被吞或开在别的页上；改待开标记+条件重试，回页/关弹窗补开
                guard pending859 == .localFiles else { return }
                pending859 = nil
                pendingPick859 = true
                schedulePick859(0)
            }) {
                AddSourceSheet(onPick: { k in
                    showAddSheet = false
                    // 等面板收起再弹编辑页，两个 sheet 不能同时弹
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { editing = MediaSource(kind: k, name: k.title) }
                }, onManage: {
                    showAddSheet = false
                    effectivePath816.wrappedValue.append(SourceRoute.added)
                }, onLocalFiles859: { pending859 = .localFiles })
            }
            .localFileImport821(picking: $pickLocal859, importing: $importing859,
                                sheetOpen881: showAddSheet || editing != nil || editItem != nil
                                    || pendingRemove711 != nil || showPick)
            // 875 H22 结果弹窗改 LocalImportCenter875 全局呈现（防 sheet 吞/pop 丢失）
            .environment(\.colorScheme, .light)   // 758 文件源全线浅色外观
            .environment(\.isWhitePage758, true)   // 手动白底（SourceHomeBackground761）补标记给 glassRows
            .tint(.black)   // 809 手动白底漏钉 tint：音乐/阅读分段扫描转圈、推入页工具栏原继承根部白 tint 白压白
            .toolbarColorScheme(.light, for: .navigationBar, .tabBar)   // 809 导航/状态栏深字（同 whitePage758）
            .preferredColorScheme(.light)   // 809 状态栏深字（主页导航栏隐藏同样）
            .dynamicTypeSize(.large)   // 759 字号锁定不跟系统文字大小
    }
}

struct SourceManagerView: View {
    @Binding var path: NavigationPath
    @EnvironmentObject var store: SourceStore
    var body: some View {
        List { Group {
            Section {
                NavigationLink(value: SourceRoute.addList) {
                    Label { VStack(alignment: .leading) { Text("添加文件源"); Text("所有支持的网盘和共享").font(.caption).foregroundStyle(.secondary) } }
                    icon: { Image(systemName: "plus.circle.fill").foregroundStyle(.pink) }
                }
                NavigationLink(value: SourceRoute.added) {
                    Label { VStack(alignment: .leading) { Text("已添加的网盘"); Text("\(store.sources.filter { !$0.kind.isMediaServer }.count) 个，可修改、删除、浏览并收藏文件夹").font(.caption).foregroundStyle(.secondary) } }
                    icon: { Image(systemName: "externaldrive.fill.badge.checkmark").foregroundStyle(.blue) }
                }
            }
        }.glassRows() }.videoHomeBackdrop685()
        .navigationTitle("文件源管理")
    }
}

// 706 添加文件源按用户 SwiftUI：已添加的网盘显示「已添加 ✓」，点它弹「重复添加」提示（705 toast，点查看进已有来源）；
// 未添加点行走真实添加流程（SourceEditor 登录/保存/选目录全保留）。局域网/协议可加多台服务器，始终显示 ＋。
struct AddSourceListView: View {
    @Binding var editing: MediaSource?
    @Binding var path: NavigationPath
    @EnvironmentObject var store: SourceStore
    @State private var toast706: AddResult705?
    @State private var pickLocal821 = false
    @State private var importing859 = false

    // 网盘顺序/图标/颜色按代码（Yandex 代码未列、真实支持，补在末尾用真实图标色）
    private let drives706: [SourceKind] = [.aliyun, .pan123, .pan115, .baidu, .quark, .guangya,
                                           .onedrive, .dropbox, .box, .pcloud, .yandex]
    private let protocols706: [SourceKind] = [.smb, .webdav, .cd2]

    private func glyph706(_ k: SourceKind) -> String {
        switch k {
        case .aliyun: return "cloud"
        case .box: return "shippingbox"
        default: return k.icon
        }
    }
    private func tint706(_ k: SourceKind) -> Color {
        k == .baidu ? .blue : k.tint   // 代码百度蓝色（真实 tint 为 indigo）
    }
    private func existing706(_ k: SourceKind) -> MediaSource? {
        store.sources.first { $0.kind == k }
    }

    var body: some View {
        // 831 分组/行换 SourceSheetKit（SheetSection/SheetGroup/SourcePickRow），推页壳保留
        SettingsPage(title: "添加文件源") {
            SheetSection(title: "网盘") {
                SheetGroup {
                    ForEach(Array(drives706.enumerated()), id: \.element) { i, k in
                        if i > 0 { SourceSheetDivider831(leading: 76) }
                        row706(k, added: existing706(k))
                    }
                }
            }
            SheetSection(title: "本地") {
                SheetGroup {
                    SourcePickRow(title: "添加本地文件", subtitle: "从「文件」选择，导入本机文件",
                                  systemImage: "folder.fill", tint: .orange) { pickLocal821 = true }
                }
            }
            SheetSection(title: "局域网 / 协议") {
                SheetGroup {
                    ForEach(Array(protocols706.enumerated()), id: \.element) { i, k in
                        if i > 0 { SourceSheetDivider831(leading: 76) }
                        row706(k, added: nil)
                    }
                }
            }
        }
        .localFileImport821(picking: $pickLocal821, importing: $importing859,
                            sheetOpen881: editing != nil)
        // 875 H22 结果弹窗改 LocalImportCenter875 全局呈现（防 sheet 吞/pop 丢失）
        .addResultToast705($toast706) { r in
            // 重复提示点「查看」：推入已添加的该网盘根目录
            if let id = r.sourceID, let s = store.source(id) {
                path.append(BrowseTarget(source: s, dir: nil))
            }
        }
    }

    private func row706(_ k: SourceKind, added: MediaSource?) -> some View {
        // 711 允许多账号：已有同类网盘仍可再添加一个账号（强身份重复在保存/登录时判）
        SourcePickRow(title: k.title, subtitle: k.addHint, systemImage: glyph706(k),
                      tint: tint706(k), badge831: added != nil ? "已添加" : nil) {
            editing = MediaSource(kind: k, name: k.title)
        }
    }
}

// 707 已添加的网盘按用户 SwiftUI：状态行（已连接/刚刚添加绿字/失效红字/本机 N 个文件夹），
// 784 换 SettingsPage/SettingsSection；700 用户取消的右上 ＋ 不加回（代码示例的 ＋ 未采用）。
struct AddedSourcesView: View {
    @Binding var editing: MediaSource?
    @EnvironmentObject var store: SourceStore
    @ObservedObject private var favs707 = FolderFavorites.shared
    @ObservedObject private var music707 = MusicStore.shared
    @ObservedObject private var reading707 = ReadingStore.shared
    @State private var picking: MediaSource?
    @State private var deleting660: MediaSource?   // 660 删来源先确认（长按不再即时删）
    @AppStorage("sources.section") private var section = 0

    // 状态口径（真实数据）：本机显收藏文件夹数（影视+音乐+阅读）；未登录/地址未填显红字原因；
    // 707 起新添加来源落盘时记 extra["addedAt707"]，10 分钟内显绿色「刚刚添加」；其余已连接。
    // 令牌过期但有刷新令牌不算失效（provider 会自动刷新），不误报。
    private func status707(_ s: MediaSource) -> (String, Color) {
        if s.kind == .local {
            let n = favs707.items.filter { $0.sourceId == s.id }.count
                + music707.folders.filter { $0.sourceId == s.id }.count
                + reading707.folders.filter { $0.sourceId == s.id }.count
            return ("\(n) 个文件夹", .primary.opacity(0.5))
        }
        if [.smb, .webdav, .cd2].contains(s.kind), s.host.trimmed.isEmpty {
            return ("地址未填写，请点修改补全", .red)
        }
        // 875 待登录占位源（同步过来的配置还没补密码；访客源账号密码都空不误报）
        if [.smb, .webdav, .cd2].contains(s.kind),
           s.extra["icsync875placeholder"] == "1" || (s.password.isEmpty && !s.username.isEmpty) {
            return ("待登录，请点修改补全密码", .red)
        }
        if !s.isLoggedIn {
            return ("登录已失效，请重新登录", .red)
        }
        if let t = s.extra["addedAt707"].flatMap(Double.init),
           Date().timeIntervalSince1970 - t < 600 {
            return ("刚刚添加", .green)
        }
        return ("已连接", .primary.opacity(0.5))
    }

    // 图标/颜色与 706 添加文件源同口径（阿里 cloud、百度蓝、Box shippingbox，其余真实 icon/tint）
    private func glyph707(_ k: SourceKind) -> String {
        switch k {
        case .aliyun: return "cloud"
        case .box: return "shippingbox"
        case .smb: return "server.rack"
        default: return k.icon
        }
    }

    var body: some View {
        let list = store.sources.filter { !$0.kind.isMediaServer }
        SettingsPage(title: "已添加的网盘") {
            if list.isEmpty {
                EmptyStateCard701(systemImage: "externaldrive.badge.plus",
                                  title: "还没有添加网盘",
                                  message: "在文件源主页点右上角 + 添加网盘或服务器")
                    .padding(.top, 8)
            } else {
                SettingsSection(dividerInset: 16) {
                    ForEach(list) { s in
                        row707(s)
                    }
                }
                .padding(.top, 8)
            }
        }
        .confirmationDialog("删除来源「\(deleting660?.name ?? "")」？",
                            isPresented: Binding(get: { deleting660 != nil }, set: { if !$0 { deleting660 = nil } }),
                            titleVisibility: .visible) {
            Button("删除来源", role: .destructive) {
                if let s = deleting660 { FolderFavorites.shared.purge(source: s.id); store.remove(s) }
                deleting660 = nil
            }
            Button("取消", role: .cancel) { deleting660 = nil }
        } message: { Text("这个来源的收藏文件夹、媒体库/音乐/阅读条目和缓存会一起移除，登录信息也会删掉；源文件本身不受影响，之后要重新添加并登录、重新扫描。") }
        .sheet(item: $picking) { DriveFolderPicker(source: $0, defaultMusic: section == 1).sheetSize623(.fixed) }
        // 700 已添加的网盘页取消顶栏 ＋（添加入口保留在文件源主页/添加文件源等其他处），707 不加回
    }

    private func row707(_ s: MediaSource) -> some View {
        let st = status707(s)
        return NavigationLink(value: BrowseTarget(source: s, dir: nil)) {
            HStack(spacing: 14) {
                Image(systemName: glyph707(s.kind)).font(.system(size: 20))
                    .foregroundStyle(s.kind == .baidu ? .blue : s.kind.tint)
                    .frame(width: 28)
                VStack(alignment: .leading, spacing: 2) {
                    Text(s.name).font(.system(size: 17)).foregroundStyle(.primary).lineLimit(1)
                    Text(st.0).font(.system(size: 13)).foregroundStyle(st.1).lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.primary.opacity(0.3))
            }
            .padding(.horizontal, 16)
            .frame(minHeight: 64)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // 左滑随 List 去除（同 704）；修改/选择目录/删除走长按菜单，删除先确认（660）
        .lockedContextMenu {
            if s.kind != .local {
                Section {
                    Button { picking = s } label: { Label("选择目录", systemImage: "checklist") }
                    Button { editing = s } label: { Label("修改", systemImage: "pencil") }
                }
                Button(role: .destructive) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { deleting660 = s } } label: { Label("删除…", systemImage: "trash") }
            }
        }
    }
}

// MARK: - Search inside starred folders (文件源 › folder › 🔍)

/// True while a starred folder is open in the 文件源 tab: the tab bar's ＋ turns into a search for starred folders only.
@MainActor
final class FavoritesNav: ObservableObject {
    static let shared = FavoritesNav()
    @Published private(set) var inFolder = false
    private var depth = 0
    func enter() { depth += 1; update() }
    func leave() { depth = max(0, depth - 1); update() }
    private func update() {
        let v = depth > 0
        if v != inFolder { inFolder = v }
    }
}

struct FavoriteFileHit: Identifiable {
    var id: String { source.id.uuidString + ":" + file.id }
    var source: MediaSource
    var file: RemoteFile
    var siblings: [RemoteFile]
    var place: String
}

extension ScanCenter {
    /// Make sure a starred folder's tree is in the snapshot DB (lists only dirs never seen or past their TTL; paced per source).
    @discardableResult
    func index(_ s: MediaSource, _ dir: RemoteFile?, progress: @escaping (String) -> Void) async -> [String] {
        guard !s.kind.isMediaServer else { return [] }
        let run = CrawlRunHandle.make(center: self, source: s, db: db(s.id), gate: gate(s), progress: progress)
        let errors933 = await run(dir)
        db(s.id).flush()
        return errors933
    }

    /// Name search over the snapshot trees of the starred folders only (no network).
    /// Runs off the main thread: walking tens of thousands of folders on every keystroke froze typing.
    func searchFavorites(_ q: String, _ favs: [FavoriteFolder]) async -> [FavoriteFileHit] {
        let t = q.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { return [] }
        var jobs: [(MediaSource, FavoriteFolder, String, [String: DirSnap])] = []
        for fav in favs {
            guard let s = SourceStore.shared.source(fav.sourceId) else { continue }
            jobs.append((s, fav, SnapshotDB.key(fav.dir), db(s.id).dirs))          // copy-on-write, no real copy
        }
        return await Task.detached(priority: .userInitiated) { Self.searchWork(t, jobs) }.value
    }

    nonisolated private static func searchWork(_ t: String, _ jobs: [(MediaSource, FavoriteFolder, String, [String: DirSnap])]) -> [FavoriteFileHit] {
        var out: [FavoriteFileHit] = []
        var seen = Set<String>()
        for (s, fav, root, db) in jobs {
            if Task.isCancelled { break }
            var stack: [(String, String, Int)] = [(root, fav.title, 0)]
            while let top = stack.popLast(), out.count < 400 {
                let (key, place, depth) = top
                guard seen.insert(s.id.uuidString + key).inserted, let snap = db[key] else { continue }
                for f in snap.children {
                    if f.isDir {
                        if ScanRules.skipDir(f.name) { continue }
                        if f.name.localizedCaseInsensitiveContains(t) {
                            out.append(FavoriteFileHit(source: s, file: f, siblings: [], place: place))
                        }
                        if depth < 12 { stack.append((f.id, place + " › " + f.name, depth + 1)) }
                    } else if f.isVideo, f.name.localizedCaseInsensitiveContains(t) {
                        out.append(FavoriteFileHit(source: s, file: f, siblings: snap.children, place: place))
                    }
                }
            }
        }
        return out.sorted { a, b in
            if a.file.isDir != b.file.isDir { return a.file.isDir }
            return a.file.name.localizedStandardCompare(b.file.name) == .orderedAscending
        }
    }
}

struct FavoriteFilesSearchView: View {
    @Environment(\.searchActive593) private var searchActive593
    @EnvironmentObject var router: PlaybackRouter
    @ObservedObject private var favs = FolderFavorites.shared
    @State private var path487 = NavigationPath()   // 1.23.487 栈根单份注册（同 SourcesView）
    @State private var q = ""
    @State private var hits: [FavoriteFileHit] = []
    @State private var indexing: String?
    @State private var toast: String?
    @State private var delHit: FavoriteFileHit?     // 1.23.182

    var body: some View {
        NavigationStack(path: $path487) {
            ZStack {
                List { Group {
                    if let indexing {
                        HStack(spacing: 10) { ProgressView().controlSize(.small); Text(indexing).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
                    }
                    if q.trimmingCharacters(in: .whitespaces).isEmpty {
                        Text("只搜索「文件源」里收藏的文件夹，不包含媒体库刮削的影片。")
                            .font(.footnote).foregroundStyle(.secondary)
                    } else if hits.isEmpty && indexing == nil {
                        ContentUnavailableView.search(text: q)
                    }
                    ForEach(hits) { h in
                        if h.file.isDir {
                            NavigationLink(value: BrowseTarget(source: h.source, dir: h.file)) { row(h) }
                                .lockedContextMenu { hitMenu(h) }
                        } else {
                            Button { router.play(PlayRequest(source: h.source, file: h.file, siblings: h.siblings)) } label: { row(h) }
                                .buttonStyle(.plain)
                                .lockedContextMenu { hitMenu(h) }
                        }
                    }
                }.glassRows() }.videoHomeBackdrop685()
                .scrollContentBackground(.hidden)
                .scrollDismissesKeyboard(.immediately)
            }
            .overlay(alignment: .bottom) {
                if let t = toast {
                    Text(t).font(.footnote).padding(.horizontal, 16).padding(.vertical, 10).glass(in: Capsule()).padding(.bottom, 90)
                        .task(id: t) { try? await Task.sleep(nanoseconds: 2_500_000_000); if toast == t { toast = nil } }
                }
            }
            .alert(delHit.map { SourceDelete.title($0.file) } ?? "", isPresented: Binding(get: { delHit != nil }, set: { if !$0 { delHit = nil } })) {
                Button("删除", role: .destructive) {
                    guard let h = delHit else { return }
                    delHit = nil
                    Task {
                        let msg = await SourceDelete.run(h.source, h.file)
                        if msg.hasPrefix("已删除") { hits.removeAll { $0.id == h.id } }
                        toast = msg
                    }
                }
                Button("取消", role: .cancel) { delHit = nil }
            } message: { Text(SourceDelete.message) }
            .navigationTitle("搜索收藏")
            .navigationBarBackButtonHidden(true)   // 518 无返回键，右滑返回
            .navigationDestination(for: BrowseTarget.self) { FolderView(target: $0, path487: $path487) }
            .searchable(text: $q, placement: Device.isPad ? .navigationBarDrawer(displayMode: .always) : .automatic, prompt: "收藏文件夹里的文件名")
            // 791 白底收藏搜索漏钉 tint：系统取消钮继承根部 .tint(.white) 白压白（同 785 全局搜索修法）
            .environment(\.colorScheme, .light)
            .environment(\.isWhitePage758, true)   // 809 根部补标记（videoHome 只挂 List，toast overlay 吃不到）
            .tint(.black)   // 808 显式黑，同全局搜索
            .toolbarColorScheme(.light, for: .navigationBar, .tabBar)   // 809 导航/状态栏深字
            .preferredColorScheme(.light)   // 809 状态栏深字
            .dynamicTypeSize(.large)   // 809 字号锁定（videoHome 只锁 List 内，标题/搜索框漏锁）
            .onChange(of: q) { _, _ in refresh() }
            // search only what is already indexed: crawling every starred folder on open listed hundreds of
            // folders in a row and risked the drives' rate limits (风控). Re-indexing is a deliberate tap.
            .onAppear { refresh() }
            .onChange(of: searchActive593) { _, on in if on { refresh() } }   // 593 保活页重新激活刷新索引
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button { Task { await buildIndex() } } label: { Image(systemName: "arrow.clockwise") }
                        .disabled(indexing != nil)
                        .accessibilityLabel("更新索引")
                }
            }
            .searchSwipeBackRoot518()
            .tapBlankDismissKeyboard801()   // 801 点空白收键盘
        }
    }

    /// 1.23.182 搜索结果长按：重新扫描 / 删除源文件
    @ViewBuilder private func hitMenu(_ h: FavoriteFileHit) -> some View {
        if h.file.isDir {
            Section {
                Button {
                    toast = "正在重新扫描 \(h.file.name)…"
                    Task { toast = await LibraryStore.shared.rescanDir(source: h.source, dir: h.file, music: MusicDirs.contains(h.source.id, h.file.id)); refresh() }
                } label: { Label("重新扫描", systemImage: "arrow.clockwise") }
            }
        }
        Section { Button(role: .destructive) { DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { delHit = h } } label: { Label("删除源文件…", systemImage: "trash") } }
    }

    private func row(_ h: FavoriteFileHit) -> some View {
        HStack(spacing: 12) {
            Image(systemName: h.file.isDir ? "folder.fill" : "film").font(.title3)
                .foregroundStyle(h.file.isDir ? h.source.kind.tint : .secondary).frame(width: 30)
            VStack(alignment: .leading, spacing: 3) {
                Text(h.file.name).lineLimit(2)
                Text(h.place).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
        }
        .contentShape(Rectangle())
    }

    @State private var searchTask: Task<Void, Never>?
    /// debounced: pinyin input fires a change per letter ("la", "la bi", …)
    private func refresh() {
        searchTask?.cancel()
        let query = q, fs = favs.items
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            let r = await ScanCenter.shared.searchFavorites(query, fs)
            guard !Task.isCancelled else { return }
            hits = r
        }
    }

    private func buildIndex() async {
        var failed933 = 0
        for f in favs.items {
            guard let s = SourceStore.shared.source(f.sourceId) else { failed933 += 1; continue }
            indexing = "正在读取 \(f.title)…"
            let errors933 = await ScanCenter.shared.index(s, f.dir) { msg in indexing = msg }
            if !errors933.isEmpty { failed933 += 1 }
            refresh()
        }
        indexing = nil
        refresh()
        toast = failed933 == 0 ? "索引更新完成" : "索引更新完成，\(failed933) 个收藏文件夹读取失败，已保留旧索引"
    }
}

/// 中文的「编辑 / 完成」（系统 EditButton 在没有中文本地化时显示 Edit）
struct ZhEditButton: View {
    @Environment(\.editMode) private var mode
    var body: some View {
        let on = mode?.wrappedValue.isEditing == true
        Button(on ? "完成" : "编辑") { withAnimation { mode?.wrappedValue = on ? .inactive : .active } }
            .fontWeight(on ? .semibold : .regular)
    }
}


extension View {
    /// 1.23.106 文件源列表：每行一张独立清玻璃卡片，去掉系统分组的黑底和分隔线
    func glassListRow(compact: Bool = false) -> some View {   // 1.23.157 compact = 文件源页小卡片
        listRowBackground(
            Group {
                if compact { FrostPane(radius: 14) }   // 1.23.159 文件源卡片 = 清玻璃（奶白 tint + 细白边，无青色光边）
                else { GlassPane(shape: RoundedRectangle(cornerRadius: 15, style: .continuous)) }
            }
            .padding(.horizontal, 16).padding(.vertical, compact ? 3 : 5)
        )
        .listRowSeparator(.hidden)
        .listRowInsets(compact ? EdgeInsets(top: 7, leading: 24, bottom: 7, trailing: 20) : EdgeInsets(top: 11, leading: 26, bottom: 11, trailing: 22))
    }
}

/// 1.23.159 文件源卡片：液态玻璃 2.0 真 Glass.clear 清玻璃（约 12% 白 tint + 0.5pt 白描边），
/// 玻璃做 listRowBackground 在行内容之下；旧系统才回退 Material + 白面。
struct FrostPane: View {
    var radius: CGFloat = 14
    var body: some View {
        let r = RoundedRectangle(cornerRadius: radius, style: .continuous)
        Group {
            if #available(iOS 26.0, *) {
                Color.clear.glassEffect(Glass.clear.tint(Color.black.opacity(0.04)), in: r)   // 758 白底清玻璃淡灰 tint
            } else {
                r.fill(.ultraThinMaterial)
                    .overlay(r.fill(Color.black.opacity(0.04)))
            }
        }
        .overlay(r.strokeBorder(Color.black.opacity(0.08), lineWidth: 0.5))   // 758 白底细灰边
        .environment(\.colorScheme, .light)   // 758 白底浅色玻璃
    }
}


/// 1.23.178 不吸顶的分组标题（List 里的一行，跟着内容滚走）
struct NonStickyHeader<C: View>: View {
    @ViewBuilder var content: C
    var body: some View {
        content
            .font(.subheadline.weight(.semibold)).foregroundStyle(.primary.opacity(0.7)).textCase(nil)
            .frame(maxWidth: .infinity, alignment: .leading)
            .padding(.top, 10)
            .listRowBackground(Color.clear)
            .listRowSeparator(.hidden)
            .listRowInsets(EdgeInsets(top: 4, leading: 20, bottom: 2, trailing: 16))
            .moveDisabled(true)
            .deleteDisabled(true)
    }
}


// MARK: - 1.23.190 文件源 › 阅读：阅读库的文件夹（漫画 / 电子书），按网盘分组，同影视的小卡片

struct ReadingSourcesList: View {
    @State private var pendingRemove711: ReadFolder?   // 711 黄星移除先确认
    @ObservedObject private var reading = ReadingStore.shared
    @EnvironmentObject var sources: SourceStore
    /// 835 文件源 › 阅读 漫画+电子书同列一起管理（kind nil 全列，行副题标明漫画/电子书）
    var kind: ReadKind? = nil
    var toast: (String) -> Void

    private var mine: [ReadFolder] { reading.folders.filter { kind == nil || $0.kind == kind } }
    private var groups: [(UUID, [ReadFolder])] {
        var order: [UUID] = []; var m: [UUID: [ReadFolder]] = [:]
        for f in mine where sources.source(f.sourceId) != nil {
            if m[f.sourceId] == nil { order.append(f.sourceId) }
            m[f.sourceId, default: []].append(f)
        }
        return order.map { ($0, m[$0]!) }
    }

    var body: some View {
        if mine.isEmpty {
            EmptyStateCard701(systemImage: "books.vertical",
                              title: kind == .comic ? "还没有漫画文件夹" : (kind == .ebook ? "还没有电子书文件夹" : "还没有阅读文件夹"),
                              message: "进入已添加的网盘，在放漫画或电子书的文件夹上长按，选「添加到阅读库」，或在星标旁的胶囊里选「漫画」「电子书」。")
                .padding(.top, 20)
        } else {
            VStack(alignment: .leading) {
                if let st = reading.status {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text(st).font(.footnote).lineLimit(1) }
                        .padding(.horizontal, 20).padding(.top, 12)
                }
                ForEach(groups, id: \.0) { g in
                    if let src = sources.source(g.0) {
                        SourceSectionHeader759(title: src.name, count: g.1.count)
                        SourceCard759 {
                            ForEach(Array(g.1.enumerated()), id: \.element.id) { i, f in
                                if i > 0 { SourceDivider759() }
                                row(f)
                            }
                        }
                    }
                }
            }
        .confirmationDialog("移出阅读库「\(pendingRemove711?.name ?? "")」？",
                            isPresented: Binding(get: { pendingRemove711 != nil }, set: { if !$0 { pendingRemove711 = nil } }),
                            titleVisibility: .visible) {
            Button("移出阅读库", role: .destructive) {
                if let f = pendingRemove711 { reading.remove(f); toast("已从阅读库移除") }
                pendingRemove711 = nil
            }
            Button("取消", role: .cancel) { pendingRemove711 = nil }
        } message: { Text("网盘里的文件不受影响，之后可以重新添加。") }
        }
    }

    @ViewBuilder private func card(_ f: ReadFolder, _ s: MediaSource) -> some View {
        HStack(spacing: S750(14)) {
            SourceIconTile759(symbol: f.kind.icon, tint: Color(red: 232/255, green: 166/255, blue: 76/255))
            SourceRowText759(title: f.dir == nil ? "\(s.name) 全部" : f.name,
                             subtitle: "\(f.kind.title) · \(reading.books.filter { $0.folderId == f.id }.count) 本")
            Spacer(minLength: S750(8))
            FolderKindPill(folder: FolderRef(sourceID: s.id.uuidString, path: "/" + f.name),
                           scope: .reading, title: "\(s.name) / \(f.name)", owners: FolderRules.brands.map(\.name), source: s, dir: f.dir) { msg, _ in toast(msg) }
            Button { pendingRemove711 = f } label: { SourceStar759() }
            .buttonStyle(.borderless)
            .accessibilityLabel("移出阅读库")
            .hit44(3)
        }
        .padding(.leading, S750(16)).padding(.trailing, S750(8))
        .frame(height: S750(56)).contentShape(Rectangle())
    }

    @ViewBuilder private func row(_ f: ReadFolder) -> some View {
        if let s = sources.source(f.sourceId) {
            Group {
                if f.dir?.isDir ?? true {
                    NavigationLink(value: BrowseTarget(source: s, dir: f.dir, scope: .reading)) { card(f, s) }
                } else {
                    card(f, s)
                }
            }
            .buttonStyle(.plain)
            .lockedContextMenu {
                Section {
                    Button {
                        toast("正在重新扫描 \(f.name)…")
                        Task { toast(await reading.enqueueAndWait933(f)) }   // 933 等真实结果再报
                    } label: { Label("重新扫描", systemImage: "arrow.clockwise") }
                }
                Section("作为") {
                    ForEach(ReadKind.allCases) { k in
                        Button { toast(reading.setFolderKind(source: s, dir: f.dir, kind: k) ?? "") } label: {
                            Label(k.title, systemImage: f.kind == k ? "checkmark" : k.icon)
                        }
                    }
                }
                Section {
                    Button(role: .destructive) { pendingRemove711 = f } label: { Label("从阅读库移除", systemImage: "trash") }
                }
            }
        }
    }
}
