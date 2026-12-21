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
    nonisolated static func musicKind(_ name: String?) -> MusicKind? {
        guard let raw = name?.trimmingCharacters(in: .whitespacesAndNewlines), !raw.isEmpty else { return nil }
        let n = raw.lowercased()
        if n.contains("有声书") || n.contains("有声小说") || n.contains("广播剧") || n.contains("audio drama") || n.contains("audiobook") || n.contains("audio book") { return .audiobook }
        if n.contains("音乐剧") || n.contains("musical") { return nil }
        if n.contains("音乐") || n.contains("music") { return .music }
        return nil
    }
    func contains(_ s: MediaSource, _ d: RemoteFile?, music: Bool = false) -> Bool {
        if music || MusicStore.shared.contains(s, d) && d != nil { return MusicStore.shared.contains(s, d) }
        if let d, Self.musicKind(d.name) != nil { return MusicStore.shared.contains(s, d) }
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
        if let d, let k = Self.musicKind(d.name) {
            if items.contains(where: { $0.id == fid(s, d) }) { items.removeAll { $0.id == fid(s, d) }; unlink(s.id, d); save() }
            let ms = MusicStore.shared
            if let f = MusicStore.folder(s.id, d) { ms.removeFolder(f); return "已从音乐库移除" }
            return ms.addFolder(source: s, dir: d, kind: k) + "，在 文件源 › 音乐"
        }
        if items.contains(where: { $0.id == fid(s, d) }) { items.removeAll { $0.id == fid(s, d) }; unlink(s.id, d); save(); return "已取消收藏，并从媒体库移除" }
        else {
            ReadChannel.leaveReading(s, d)     // 1.23.190 收藏到影视 = 移出阅读库
            restoreSub(fid(s, d))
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
            guard let d = f.dir, let k = Self.musicKind(d.name), let s = store.source(f.sourceId) else { continue }
            if !MusicStore.shared.contains(s, d) { MusicStore.shared.addFolder(source: s, dir: d, kind: k) }
            remove(f)
        }
    }
    /// 1.23.190 以前（1.23.189）设成漫画 / 电子书的文件夹还留在影视收藏里：移出影视收藏和媒体库，只留在阅读库
    func migrateReading(_ store: SourceStore) {
        for f in items {
            guard let d = f.dir, ReadDirs.contains(f.sourceId, d.id) else { continue }
            remove(f)
        }
        let lib = LibraryStore.shared
        for f in lib.folders where f.dir.isDir && f.dir.meta["root"] != "1" && ReadDirs.contains(f.sourceId, f.dir.id) { lib.removeFolder(f) }
    }
    /// 多设备同步: favourites another device made on this drive (no scan: their films come with the snapshot).
    func adoptSynced(_ favs: [FavoriteFolder]) {
        let have = Set(items.map(\.id))
        let add = favs.filter { !have.contains($0.id) && Self.musicKind($0.dir?.name) == nil && !isReadingFav($0) }
        guard !add.isEmpty else { return }
        items += add
        save()
    }
    func isReadingFav(_ f: FavoriteFolder) -> Bool { f.dir.map { ReadDirs.contains(f.sourceId, $0.id) } ?? false }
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

extension Notification.Name { static let openSourceManager = Notification.Name("openSourceManager") }

enum SourceRoute: Hashable { case manage, addList, added }

/// 文件源 tab: starred folders only.
struct FavoriteSourcesView: View {
    @EnvironmentObject var store: SourceStore
    @ObservedObject private var favs = FolderFavorites.shared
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

    /// 1.23.158：按网盘（文件源）分组，组内保持收藏顺序；值是 favs.items 的下标
    private var favGroups: [(UUID, [Int])] {
        var order: [UUID] = []; var m: [UUID: [Int]] = [:]
        for (i, f) in favs.items.enumerated() where store.source(f.sourceId) != nil && !favs.isReadingFav(f) {
            if m[f.sourceId] == nil { order.append(f.sourceId) }
            m[f.sourceId, default: []].append(i)
        }
        return order.map { ($0, m[$0]!) }
    }

    @ViewBuilder private func favRow(_ f: FavoriteFolder) -> some View {
        if let s = store.source(f.sourceId) {
            NavigationLink(value: BrowseTarget(source: s, dir: f.dir)) {
                HStack(spacing: 12) {
                    Image(systemName: "folder.fill").font(.headline).foregroundStyle(s.kind.tint)
                        .frame(width: 32, height: 32)
                        .glass(in: RoundedRectangle(cornerRadius: 10, style: .continuous), tint: s.kind.tint.opacity(0.25))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(f.title).font(.subheadline.weight(.semibold)).lineLimit(1)
                        Text("收藏文件夹").font(.caption).foregroundStyle(.secondary).lineLimit(1)
                    }
                    Spacer(minLength: 0)
                    Button { favs.remove(f); toast = "已取消收藏，并从媒体库移除" } label: {
                        Image(systemName: "star.fill").foregroundStyle(.yellow).frame(width: 38, height: 38).contentShape(Rectangle())
                    }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("取消收藏")
                    .hit44(3)
                }
            }
            .swipeActions {
                Button(role: .destructive) { favs.remove(f) } label: { Label("取消收藏", systemImage: "star.slash") }
            }
            .lockedContextMenu {
              Section {
                Button {
                    toast = "正在重新扫描 \(f.title)…"
                    Task { await library.rescanDir(source: s, dir: f.dir); toast = "已重新扫描 \(f.title)" }
                } label: { Label("重新扫描", systemImage: "arrow.clockwise") }
                Button {
                    toast = "正在只扫新增 \(f.title)…"
                    Task { await library.rescanDir(source: s, dir: f.dir, newOnly: true); toast = "已扫完新增 \(f.title)" }
                } label: { Label("只扫新增文件", systemImage: "plus.magnifyingglass") }
                ReadingAddMenu(source: s, dir: f.dir) { toast = $0 }   // 1.23.185 阅读
              }
              Section {
                Button(role: .destructive) { favs.remove(f); toast = "已取消收藏，并从媒体库移除" } label: { Label("取消收藏", systemImage: "star.slash") }
              }
            }
            .glassListRow(compact: true)   // 1.23.146 放在 lockedContextMenu 之后，否则 iOS 27 SDK 下行背景被 MenuFreeze 挡住变黑
        }
    }

    var body: some View {
        NavigationStack(path: $path) {
            ZStack {
                VideoSharedBackdrop565() // 1.23.565 与影视主页共用大海报色
                VStack(spacing: 0) {
                Picker("", selection: $section) { Text("影视").tag(0); Text("音乐").tag(1); Text("阅读").tag(2) }   // 1.23.190 阅读
                    .pickerStyle(.segmented).padding(.horizontal, 16).padding(.top, 4).padding(.bottom, 6)
                if section == 1 {
                    MusicSourcesList { toast = $0 }
                } else if section == 2 {
                    ReadingSourcesList(kind: .ebook) { toast = $0 }
                } else if favs.items.isEmpty {
                    VStack(spacing: 14) {
                        Image(systemName: "star.square.on.square").font(.system(size: 40)).foregroundStyle(.secondary)
                        Text("还没有收藏的文件夹").font(.subheadline.weight(.semibold))
                        Text("点右下角的 ＋，进入已添加的网盘，在想看的电影、电视剧文件夹上长按选「收藏」，或在文件夹里点右上角 ⋯ 收藏。")
                            .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 40)
                        Button { showAddSheet = true } label: { Label("添加 / 管理网盘", systemImage: "plus") }
                            .buttonStyle(.borderedProminent)
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity)
                } else {
                    List { Group {
                        // 1.23.158 按网盘分组（同音乐页的分组标题）
                        ForEach(favGroups, id: \.0) { g in
                            // 1.23.178 分组标题做成普通行：plain 列表的 section header 会吸顶，滑动时网盘名一直压在上面
                            Section {
                                if let s = store.source(g.0) { NonStickyHeader { Label(s.name, systemImage: s.kind.icon) } }
                                ForEach(g.1.map { favs.items[$0] }) { f in favRow(f) }
                                    .onMove { src, dst in favs.move(from: IndexSet(src.map { g.1[$0] }), to: dst < g.1.count ? g.1[dst] : g.1.last! + 1) }
                            }
                            .listSectionSeparator(.hidden)
                        }
                    } }   // 1.23.153 去掉 glassPage：列表自带的第二层背景和页面背景错位，形成顶部色带（页面已有 AuroraBackground）
                    .listStyle(.plain)
                    .scrollContentBackground(.hidden)
                }
                }
                if let t = toast {
                    VStack { Spacer(); Text(t).font(.footnote).padding(.horizontal, 16).padding(.vertical, 10).glass(in: Capsule()).padding(.bottom, 90) }
                        .task(id: t) { try? await Task.sleep(nanoseconds: 2_500_000_000); if toast == t { toast = nil } }
                }
            }
            .sheet(item: $editItem) { EditInfoView(item: $0).environmentObject(library).sheetSize623(.large) }
            .confirmationDialog("选择要编辑匹配的影片", isPresented: $showPick, titleVisibility: .visible) {
                ForEach(pickList.prefix(15)) { it in Button(it.year.map { "\(it.title) (\($0))" } ?? it.title) { editItem = it } }
            }
            .navigationTitle("文件源")
            // 1.23.487 本栈 BrowseTarget 只在栈根注册这一份，子文件夹递归靠它（path 传给 FolderView 供智能文件夹 append）
            .navigationDestination(for: BrowseTarget.self) {
                FolderView(target: $0, path487: $path)
                    .onAppear { FavoritesNav.shared.enter() }
                    .onDisappear { FavoritesNav.shared.leave() }
            }
            .navigationDestination(for: SourceRoute.self) { r in
                switch r {
                case .manage: SourceManagerView(path: $path)
                case .addList: AddSourceListView(editing: $editing)
                case .added: AddedSourcesView(editing: $editing)
                }
            }
            .toolbar { if section == 0 && !favs.items.isEmpty { ToolbarItem(placement: .topBarTrailing) { ZhEditButton() } } }
            .task { favs.migrateMusic(store); favs.migrateReading(store) }
            .sheet(item: $editing) { SourceEditor(source: $0).sheetSize623(.large) }
            .onReceive(NotificationCenter.default.publisher(for: .showSourcesSection)) { n in
                // 1.23.48：星标旁选了类型 → 回到文件源首页对应分段（影视 / 音乐）
                if let sec = n.object as? Int { section = sec; path = NavigationPath() }
            }
            .onReceive(NotificationCenter.default.publisher(for: .openSourceManager)) { _ in
                if path.isEmpty { showAddSheet = true }
            }
            .sheet(isPresented: $showAddSheet) {
                AddSourceSheet(onPick: { k in
                    showAddSheet = false
                    // 等面板收起再弹编辑页，两个 sheet 不能同时弹
                    DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { editing = MediaSource(kind: k, name: k.title) }
                }, onManage: {
                    showAddSheet = false
                    path.append(SourceRoute.added)
                })
            }
        }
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
        }.glassRows() }.glassPage()
        .navigationTitle("文件源管理")
    }
}

struct AddSourceListView: View {
    @Binding var editing: MediaSource?
    var body: some View {
        List { Group {
            let kinds = SourceKind.allCases.filter { $0 != .local && !$0.isMediaServer }
            Section("网盘") {
                ForEach(kinds.filter { ![.smb, .webdav, .cd2].contains($0) }) { row($0) }
            }
            Section("局域网 / 协议") {
                ForEach(kinds.filter { [.smb, .webdav, .cd2].contains($0) }) { row($0) }
            }
        }.glassRows() }.glassPage()
        .navigationTitle("添加文件源")
    }
    private func row(_ k: SourceKind) -> some View {
        Button { editing = MediaSource(kind: k, name: k.title) } label: {
            HStack { Label(k.title, systemImage: k.icon).foregroundStyle(.primary); Spacer(); Image(systemName: "plus").foregroundStyle(.secondary) }
        }
        .tint(k.tint)
    }
}

struct AddedSourcesView: View {
    @Binding var editing: MediaSource?
    @EnvironmentObject var store: SourceStore
    @State private var picking: MediaSource?
    @State private var deleting660: MediaSource?   // 660 删来源先确认（左滑/长按不再即时删）
    @AppStorage("sources.section") private var section = 0
    var body: some View {
        let list = store.sources.filter { !$0.kind.isMediaServer }
        List { Group {
            if list.isEmpty { Text("还没有添加网盘").foregroundStyle(.secondary) }
            ForEach(list) { s in
                NavigationLink(value: BrowseTarget(source: s, dir: nil)) {
                    HStack(spacing: 12) {
                        Image(systemName: s.kind.icon).foregroundStyle(s.kind.tint).frame(width: 30)
                        VStack(alignment: .leading, spacing: 2) {
                            Text(s.name)
                            Text(s.kind.title).font(.caption).foregroundStyle(.secondary)
                        }
                        Spacer()
                        if !s.isLoggedIn { Text("未登录").font(.caption2).foregroundStyle(.orange) }
                    }
                }
                .swipeActions {
                    if s.kind != .local {
                        Button(role: .destructive) { deleting660 = s } label: { Label("删除…", systemImage: "trash") }
                        Button { editing = s } label: { Label("修改", systemImage: "pencil") }.tint(.blue)
                        Button { picking = s } label: { Label("选择目录", systemImage: "checklist") }.tint(.orange)
                    }
                }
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
        }.glassRows() }.glassPage()
        .navigationTitle("已添加的网盘")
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
        .toolbar {
            ToolbarItem(placement: .topBarTrailing) {
                NavigationLink(value: SourceRoute.addList) { Image(systemName: "plus") }.accessibilityLabel("添加来源")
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
    func index(_ s: MediaSource, _ dir: RemoteFile?, progress: @escaping (String) -> Void) async {
        guard !s.kind.isMediaServer else { return }
        let run = CrawlRunHandle.make(center: self, source: s, db: db(s.id), gate: gate(s), progress: progress)
        await run(dir)
        db(s.id).flush()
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
                AuroraBackground()
                List { Group {
                    if let indexing {
                        HStack(spacing: 10) { ProgressView().controlSize(.small); Text(indexing).font(.footnote).foregroundStyle(.secondary).lineLimit(1) }
                            .listRowBackground(Color.clear)
                    }
                    if q.trimmingCharacters(in: .whitespaces).isEmpty {
                        Text("只搜索「文件源」里收藏的文件夹，不包含媒体库刮削的影片。")
                            .font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.clear)
                    } else if hits.isEmpty && indexing == nil {
                        ContentUnavailableView.search(text: q).listRowBackground(Color.clear)
                    }
                    ForEach(hits) { h in
                        if h.file.isDir {
                            NavigationLink(value: BrowseTarget(source: h.source, dir: h.file)) { row(h) }
                                .listRowBackground(Color.clear)
                                .lockedContextMenu { hitMenu(h) }
                        } else {
                            Button { router.play(PlayRequest(source: h.source, file: h.file, siblings: h.siblings)) } label: { row(h) }
                                .buttonStyle(.plain).listRowBackground(Color.clear)
                                .lockedContextMenu { hitMenu(h) }
                        }
                    }
                }.glassRows() }.glassPage()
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
            .searchable(text: $q, prompt: "收藏文件夹里的文件名")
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
        }
    }

    /// 1.23.182 搜索结果长按：重新扫描 / 删除源文件
    @ViewBuilder private func hitMenu(_ h: FavoriteFileHit) -> some View {
        if h.file.isDir {
            Section {
                Button {
                    toast = "正在重新扫描 \(h.file.name)…"
                    Task { await LibraryStore.shared.rescanDir(source: h.source, dir: h.file, music: MusicDirs.contains(h.source.id, h.file.id)); toast = "已重新扫描 \(h.file.name)"; refresh() }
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
        for f in favs.items {
            guard let s = SourceStore.shared.source(f.sourceId) else { continue }
            indexing = "正在读取 \(f.title)…"
            await ScanCenter.shared.index(s, f.dir) { msg in indexing = msg }
            refresh()
        }
        indexing = nil
        refresh()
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
                Color.clear.glassEffect(Glass.clear.tint(Color.white.opacity(0.12)), in: r)
            } else {
                r.fill(.ultraThinMaterial)
                    .overlay(r.fill(Color.white.opacity(0.12)))
            }
        }
        .overlay(r.strokeBorder(Color.white.opacity(0.28), lineWidth: 0.5))
        .environment(\.colorScheme, .dark)
    }
}


/// 1.23.178 不吸顶的分组标题（List 里的一行，跟着内容滚走）
struct NonStickyHeader<C: View>: View {
    @ViewBuilder var content: C
    var body: some View {
        content
            .font(.subheadline.weight(.semibold)).foregroundStyle(.white.opacity(0.7)).textCase(nil)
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
    @ObservedObject private var reading = ReadingStore.shared
    @EnvironmentObject var sources: SourceStore
    /// 1.23.248 漫画文件夹搬到 设置 › 漫画：文件源 › 阅读 只列电子书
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
            VStack(spacing: 14) {
                Image(systemName: "books.vertical").font(.system(size: 40)).foregroundStyle(.secondary)
                Text(kind == .comic ? "还没有漫画文件夹" : (kind == .ebook ? "还没有电子书文件夹" : "还没有阅读文件夹")).font(.headline)
                Text("进入已添加的网盘，在放漫画或电子书的文件夹上长按，选「添加到阅读库」，或在星标旁的胶囊里选「漫画」「电子书」。")
                    .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center).padding(.horizontal, 40)
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
        } else {
            List { Group {
                if kind == .ebook, reading.folders.contains(where: { $0.kind == .comic }) {
                    Text("漫画文件夹在漫画主页「我的」里管理").font(.footnote).foregroundStyle(.secondary).listRowBackground(Color.clear)
                }
                if let s = reading.status {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text(s).font(.footnote).lineLimit(1) }
                        .listRowBackground(Color.clear)
                }
                ForEach(groups, id: \.0) { g in
                    Section {
                        if let s = sources.source(g.0) { NonStickyHeader { Label(s.name, systemImage: s.kind.icon) } }
                        ForEach(g.1) { f in row(f) }
                    }
                    .listSectionSeparator(.hidden)
                }
            } }
            .listStyle(.plain)
            .scrollContentBackground(.hidden)
        }
    }

    @ViewBuilder private func card(_ f: ReadFolder, _ s: MediaSource) -> some View {
        HStack(spacing: 12) {
            Image(systemName: f.kind.icon).font(.headline).foregroundStyle(s.kind.tint)
                .frame(width: 32, height: 32)
                .glass(in: RoundedRectangle(cornerRadius: 10, style: .continuous), tint: s.kind.tint.opacity(0.25))
            VStack(alignment: .leading, spacing: 3) {
                Text(f.dir == nil ? "\(s.name) 全部" : f.name).font(.subheadline.weight(.semibold)).lineLimit(1)
                Text("\(f.kind.title) · \(reading.books.filter { $0.folderId == f.id }.count) 本").font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            Spacer(minLength: 0)
            Button { reading.remove(f); toast("已从阅读库移除") } label: {
                Image(systemName: "star.fill").foregroundStyle(.yellow).frame(width: 38, height: 38).contentShape(Rectangle())
            }
            .buttonStyle(.borderless)
            .accessibilityLabel("移出阅读库")
            .hit44(3)
        }
    }

    @ViewBuilder private func row(_ f: ReadFolder) -> some View {
        if let s = sources.source(f.sourceId) {
            Group {
                if f.dir?.isDir ?? true {
                    NavigationLink(value: BrowseTarget(source: s, dir: f.dir)) { card(f, s) }
                } else {
                    card(f, s)
                }
            }
            .swipeActions {
                Button(role: .destructive) { reading.remove(f); toast("已从阅读库移除") } label: { Label("移除", systemImage: "trash") }
            }
            .lockedContextMenu {
                Section {
                    Button { reading.enqueue(f); toast("正在重新扫描 \(f.name)") } label: { Label("重新扫描", systemImage: "arrow.clockwise") }
                }
                Section("作为") {
                    ForEach(ReadKind.allCases) { k in
                        Button { toast(reading.setFolderKind(source: s, dir: f.dir, kind: k) ?? "") } label: {
                            Label(k.title, systemImage: f.kind == k ? "checkmark" : k.icon)
                        }
                    }
                }
                Section {
                    Button(role: .destructive) { reading.remove(f); toast("已从阅读库移除") } label: { Label("从阅读库移除", systemImage: "trash") }
                }
            }
            .glassListRow(compact: true)
        }
    }
}
