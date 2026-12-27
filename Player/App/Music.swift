import Foundation
import SwiftUI
import CryptoKit
import ImageIO

// MARK: - 音乐库
// 用户在文件源里长按文件夹 ›「添加到音乐库」，只扫这些文件夹里的音频文件（不自动扫描，115 每次列目录间隔 1.2 秒）。
// 歌名 / 歌手 / 专辑先按「歌手/专辑/01 歌名」的目录和文件名推断，播放时再用文件自带的标签补全（系统播放器能读的格式）。
// Emby / Jellyfin 直接读服务器的音乐库（标签、封面都由服务器给）。

extension FileKinds {
    static let audio: Set<String> = ["mp3", "m4a", "aac", "flac", "alac", "wav", "aiff", "aif", "caf", "m4b", "ape", "dsf", "dff", "wma",
                                     "ogg", "oga", "opus", "wv", "tak", "ec3", "eac3", "ac3", "mka", "dts", "thd", "mlp"]
    // 881 FileKinds.image 归一到 Models.swift 十一格式（含 heic/heif），此处旧四格式定义删除
}

extension RemoteFile {
    var isAudio: Bool {
        if let t = meta["type"] { return t == "Audio" }
        return !isDir && FileKinds.audio.contains(ext)
    }
}

/// 添加文件夹时选的「目录里的内容」。有声书、播客记住每集听到哪里、按文件名顺序播；环境音单曲循环。
enum MusicKind: String, Codable, CaseIterable, Identifiable {
    case music, audiobook, podcast, ambient
    var id: String { rawValue }
    var title: String {
        switch self {
        case .music: return "音乐"
        case .audiobook: return "有声书"
        case .podcast: return "播客"
        case .ambient: return "环境音"
        }
    }
    var icon: String {
        switch self {
        case .music: return "music.note"
        case .audiobook: return "book.closed"
        case .podcast: return "antenna.radiowaves.left.and.right"
        case .ambient: return "leaf"
        }
    }
    /// 记播放进度、按顺序播
    var spoken: Bool { self == .audiobook || self == .podcast }
    /// 添加网盘文件夹时可选的类型（1.23.36 起没有播客）
    static var folderKinds: [MusicKind] { allCases.filter { $0 != .podcast } }
}

/// 1.23.46：音乐库里的文件夹（来源 + 文件夹 id），影视扫描遇到就跳过，避免把音乐目录当影视扫
enum MusicDirs {
    private static let lock = NSLock()
    nonisolated(unsafe) private static var ids = Set<String>()
    static func set(_ fs: [MusicFolder]) {
        // 整盘加进音乐库的不算（不能让整个网盘都跳过影视）
        let s = Set(fs.compactMap { f in f.dir.map { f.sourceId.uuidString + ":" + $0.id } })
        lock.lock(); ids = s; lock.unlock()
    }
    static func contains(_ source: UUID, _ dirId: String) -> Bool {
        lock.lock(); defer { lock.unlock() }
        return ids.contains(source.uuidString + ":" + dirId)
    }
}

struct MusicFolder: Codable, Identifiable, Hashable {
    var id = UUID()
    var sourceId: UUID
    var dir: RemoteFile?
    var title: String
    var scannedAt: Date?
    /// 旧数据没有这个字段，当作音乐
    var kind: MusicKind? = nil
    var k: MusicKind { kind ?? .music }
    /// 1.23.65 增量扫描：子文件夹相对路径 → "修改时间|是否末级|子项数"
    var stamps: [String: String]? = nil
}

/// 1.23.65 音乐扫描方式：扫描新歌（默认，增量）/ 完整重扫
enum MusicScanMode { case newOnly, full }

struct MusicScanTally {
    var added = 0, updated = 0, removed = 0
    static func + (a: Self, b: Self) -> Self { .init(added: a.added + b.added, updated: a.updated + b.updated, removed: a.removed + b.removed) }
    var text: String { "新增 \(added)、更新 \(updated)、移除 \(removed)" }
}

struct MusicTrack: Codable, Identifiable, Hashable {
    var id: String                 // "<source uuid>:<file id>"
    var sourceId: UUID
    var folderId: UUID
    var file: RemoteFile
    var title: String
    var artist: String
    var album: String
    var track: Int?
    var disc: Int?
    var duration: Double?
    /// local cover file name (Covers dir) or an http URL (Emby / Jellyfin)
    var cover: String?
    var tagged = false
    /// 同名 .lrc / .ttml（855）
    var lyrics: RemoteFile?
    /// 标签里的年份 / 专辑艺人
    var year: Int?
    var albumArtist: String?
    /// 手动选的封面，读标签时不覆盖
    var coverManual: Bool?
    /// 1.23.47：封面是文件夹里的 cover.jpg / 唯一一张图猜的；标签里有封面就换成标签的
    var coverFolder: Bool?
    /// 1.23.71：文件夹里的 cover.mp4 动态封面（Covers 目录里的本地文件名）
    var motionCover: String?
    /// 1.23.596：歌手文件夹（专辑上级目录）里的动态海报文件，扫描时存进 Covers（本地文件名）
    var artistMotionCover: String?
    /// 第一次扫到的时间（最近添加专辑）
    var added: Date?
    /// 手动刮削过：之后读标签不再覆盖歌名 / 歌手 / 专辑 / 年份 / 曲序
    var metaManual: Bool?
    /// CUE 整轨分割出来的虚拟分轨：在整轨文件里的起止秒数（cueEnd 为空 = 放到文件结尾）
    var cueStart: Double?
    var cueEnd: Double?
    /// ReplayGain（dB / 峰值），读标签时写入
    var rgTrack: Double?
    var rgAlbum: Double?
    var rgTrackPeak: Double?
    var rgAlbumPeak: Double?
    /// 1.23.33 专辑归并（MusicGrouping）：合辑标记、MusicBrainz 专辑 ID、所在子文件夹（相对音乐库文件夹，CD1/Disc 2 这层已去掉）
    var compilation: Bool?
    var mbAlbumId: String?
    /// 1.23.222 MusicBrainz 歌手 / 专辑歌手 ID（标签自带）、ARTISTS 多值标签
    var mbArtistId: String?
    var mbAlbumArtistId: String?
    var artistsTag: [String]?
    var dir: String?
    /// 归并结果：专辑 key、专辑艺人、专辑显示名；groupAuto = 手动合并前的自动 key（手动合并按它记）
    var groupKey: String?
    var groupArtist: String?
    var groupTitle: String?
    var groupAuto: String?
    /// 1.23.62：标签里的流派（地区分类用）
    var genre: String?

    var isCue: Bool { cueStart != nil }
    /// 离线缓存按文件算：同一个整轨文件的分轨共用一份
    var offlineId: String { isCue ? sourceId.uuidString + ":" + file.id : id }

    /// 专辑归在谁名下：专辑艺人优先
    var albumArtistName: String { groupArtist ?? rawAlbumArtistName }
    var rawAlbumArtistName: String { (albumArtist?.isEmpty == false ? albumArtist : nil) ?? artist }
    var albumKey: String { groupKey ?? legacyAlbumKey }
    /// 1.23.32 之前的 key：专辑艺人（缺则歌手）+ 专辑名
    var legacyAlbumKey: String { (rawAlbumArtistName + "\u{1}" + album).lowercased() }
    /// 专辑页显示的专辑名（归并后同一张专辑统一）
    var albumTitle: String { groupTitle ?? album }
    mutating func clearGroup() { groupKey = nil; groupArtist = nil; groupTitle = nil; groupAuto = nil }
}

struct MusicAlbum: Identifiable, Hashable {
    var id: String
    var title: String
    var artist: String
    var cover: String?
    var tracks: [MusicTrack]
    var year: Int? = nil
    /// 总时长（秒，只算知道时长的歌）
    var duration: Double { tracks.compactMap(\.duration).reduce(0, +) }

    /// 1.23.585 OST 判定：专辑名/歌手/曲目流派/所在目录含
    /// OST（独立词，Lost/Ghost 这类不算）/ O.S.T / Soundtrack /
    /// 原声 / 原声带 / 影视配乐 / 电影配乐 / 电视剧配乐 / 动漫配乐
    var isOST585: Bool {
        let fields = [title, artist]
            + tracks.prefix(3).flatMap { [$0.genre ?? "", $0.dir ?? "", $0.album] }
        return fields.contains { Self.isOSTText585($0) }
    }

    private static func isOSTText585(_ s: String) -> Bool {
        if s.isEmpty { return false }
        let cn = ["原声", "影视配乐", "电影配乐", "电视剧配乐", "动漫配乐", "动画配乐"]
        if cn.contains(where: { s.contains($0) }) { return true }
        let lower = s.lowercased()
        if lower.contains("soundtrack") || lower.contains("o.s.t") { return true }
        // OST 必须是独立词（前后不是英文字母），防 Lost/Ghost/Cost 误判
        return s.range(of: "(?<![A-Za-z])OST(?![A-Za-z])",
                       options: [.regularExpression, .caseInsensitive]) != nil
    }
}

struct MusicArtist: Identifiable {
    var id: String { name }
    var name: String
    var albums: [MusicAlbum]
}

@MainActor
final class MusicStore: ObservableObject {
    /// 1.23.188：音乐（含环境音）和有声书分成两个独立的库（各自的文件夹、曲目、封面、扫描、读标签），播放器还是同一个。
    /// 音乐 → Application Support/Music；有声书 → Application Support/Audiobooks（见 AudiobookStore.swift）
    enum Channel { case music, audiobook }
    static let shared = MusicStore(.music)
    static let books = MusicStore(.audiobook)
    let channel: Channel
    var isBooks: Bool { channel == .audiobook }

    @Published var folders: [MusicFolder] = [] { didSet { kindMap = Dictionary(folders.map { ($0.id, $0.k) }, uniquingKeysWith: { a, _ in a }); Self.libraryChanged(self); MusicDirs.set(MusicStore.allFolders) } }
    /// A16 曲目 id 索引（store(ofTrack:) 用），tracks 变了才重建
    private var idIndexCache: Set<String>?
    var idIndex: Set<String> { if let c = idIndexCache { return c }; let c = Set(tracks.map(\.id)); idIndexCache = c; return c }
    @Published var tracks: [MusicTrack] = [] { didSet { idIndexCache = nil; Self.libraryChanged(self); rebuildPinyin(); if !isBooks { ArtistAlias.shared.scheduleAuto(); MusicRegions.shared.schedule() } } }
    /// 1.23.24：文件夹套文件夹（例如整个网盘加成「音乐」，里面的「有声书」又单独加成有声书）时，
    /// 同一个文件只算在最里层那个文件夹，类型跟最里层走，不会两边都出现
    nonisolated(unsafe) private static var owners: [String: UUID]?
    /// 任一库的文件夹 / 曲目变了：两个库的分组缓存都失效（文件夹套文件夹、单本标记互移要跨库判断）
    static func libraryChanged(_ who: MusicStore) {
        owners = nil
        who.invalidateDerived593()
        let other = who.isBooks ? shared : books
        if other !== who { other.invalidateDerived593() }
    }
    private static func depth(_ f: MusicFolder) -> Int {
        guard let d = f.dir else { return 0 }
        let n = d.path.split(separator: "/").count
        return n > 0 ? n : 1
    }
    private func ownerMap() -> [String: UUID] {
        if let o = Self.owners { return o }
        let folders = MusicStore.allFolders, tracks = MusicStore.allTracks
        // 1.23.27：有的网盘 path 不是完整路径，按层级判断会判错。改成：同一个文件出现在几个文件夹里时，
        // 归文件少的那个（里层文件夹一定比外层少）；一样多再看层级
        let dep = Dictionary(folders.map { ($0.id, Self.depth($0)) }, uniquingKeysWith: { a, _ in a })
        var size: [UUID: Int] = [:]
        for t in tracks { size[t.folderId, default: 0] += 1 }
        var o: [String: UUID] = [:]
        var best: [String: (Int, Int)] = [:]
        for t in tracks {
            let n = size[t.folderId] ?? 0, d = dep[t.folderId] ?? 0
            if let b = best[t.id], b.0 < n || (b.0 == n && b.1 >= d) { continue }
            best[t.id] = (n, d); o[t.id] = t.folderId
        }
        Self.owners = o
        return o
    }
    /// 同一个文件在几个文件夹里时，它算在哪个文件夹（跨音乐库和有声书库）
    func owningFolder(of trackId: String) -> UUID? { ownerMap()[trackId] }
    /// 这个文件夹下面又单独加进音乐库的子文件夹（扫描时跳过，交给它自己）
    private func childFolderDirIds(of folder: MusicFolder) -> Set<String> {
        Set(MusicStore.allFolders.filter { $0.id != folder.id && $0.sourceId == folder.sourceId }.compactMap { $0.dir?.id })
    }
    private var kindMap: [UUID: MusicKind] = [:]
    func kind(of t: MusicTrack) -> MusicKind {
        if PodcastStore.isPodcast(t) { return .podcast }
        let k = MusicStore.books.kindMap[t.folderId] ?? MusicStore.shared.kindMap[t.folderId] ?? .music
        // 有声书里单本「标记为音乐」
        if k != .music, BookPrefs.shared.asMusic.contains(t.albumKey) { return .music }
        // 音乐里单张专辑「标记为有声书」
        if k == .music, BookPrefs.shared.asBook.contains(t.albumKey) { return .audiobook }
        return k
    }
    /// 文件夹本身的类型（不算单本 / 单张的标记）
    func folderKind(of t: MusicTrack) -> MusicKind { MusicStore.books.kindMap[t.folderId] ?? MusicStore.shared.kindMap[t.folderId] ?? .music }
    /// 书的设置变了（标记为音乐 / 从 App 移除）：重新分组（标记会让一本书在两个库之间显示，两边都刷新）
    func regroup() { for s in MusicStore.stores { s.invalidateDerived593(); s.objectWillChange.send() } }
    /// 改了书名 / 作者后旧 id → 新 id（打开着的页面跟过去）
    @Published var renamedBooks: [String: String] = [:]
    /// 音乐库里出现过的类型（音乐总在第一个）
    var kindsPresent: [MusicKind] {
        let ks = Set(MusicStore.allFolders.map(\.k))
        // 1.23.36：网盘播客不再显示（播客改成在线订阅，单独一个标签）
        return MusicKind.folderKinds.filter { $0 == .music || ks.contains($0) }
    }
    /// 歌名 / 歌手 / 专辑 → 拼音搜索键，后台算好
    private var pinyin: [String: String] = [:]
    private var pinyinTask: Task<Void, Never>?

    private func rebuildPinyin() {
        pinyinTask?.cancel()
        let ts = tracks, old = pinyin
        pinyinTask = Task.detached(priority: .utility) {
            try? await Task.sleep(nanoseconds: 1_500_000_000)
            var out: [String: String] = [:]
            for (i, t) in ts.enumerated() {
                if i % 500 == 0, Task.isCancelled { return }
                autoreleasepool {
                    for f in [t.title, t.artist, t.album] where out[f] == nil {
                        out[f] = old[f] ?? PinyinKey.key(f)
                    }
                }
            }
            let done = out
            await MainActor.run { self.pinyin = done }
        }
    }

    /// 支持原文、全拼、首字母（「zjl」「zhoujielun」都能搜到周杰伦）
    func matches(_ s: String, _ q: String) -> Bool {
        if q.isEmpty || s.localizedCaseInsensitiveContains(q) { return true }
        guard let k = pinyin[s] ?? (isBooks ? MusicStore.shared : MusicStore.books).pinyin[s], !k.isEmpty else { return false }
        let qq = q.lowercased().filter { $0 != " " }
        return !qq.isEmpty && qq.allSatisfy({ $0.isASCII }) && PinyinKey.match(k, qq)
    }
    @Published var scanning: String?
    @Published var lastResult: String?
    /// 1.23.50：扫描 / 提示属于哪一类（音乐的只在音乐页显示，有声书的只在有声书页显示…）；nil = 各页都显示
    @Published var activeKind: MusicKind?
    func showsNote(_ k: MusicKind) -> Bool { activeKind == k } // 1.23.121 只在自己类型的页面显示

    /// 1.23.50：这个网盘文件夹属于哪个音乐库文件夹（本身就是，或在它下面）。inherited：调用方已知它在音乐库里，按曲目路径再找一次
    func owner(_ s: MediaSource, _ dir: RemoteFile?, inherited: Bool) -> MusicFolder? {
        guard let dir else { return nil }
        let folders = MusicStore.allFolders, tracks = MusicStore.allTracks, mvs = MusicStore.shared.mvs + MusicStore.books.mvs
        if let f = folders.first(where: { $0.sourceId == s.id && $0.dir?.id == dir.id }) { return f }
        func trim(_ p: String) -> String { p.hasSuffix("/") ? String(p.dropLast()) : p }
        let p = trim(dir.path)
        if !p.isEmpty, let f = folders.first(where: { f in
            guard f.sourceId == s.id, let d = f.dir else { return false }
            let dp = trim(d.path)
            return !dp.isEmpty && p.hasPrefix(dp + "/")
        }) { return f }
        guard inherited else { return nil }
        let seg = "/" + dir.name + "/"
        if let t = tracks.first(where: { $0.sourceId == s.id && (($0.file.meta["dirPath"] ?? "") + "/").contains(seg) }) ?? mvs.first(where: { $0.sourceId == s.id && (($0.file.meta["dirPath"] ?? "") + "/").contains(seg) }) {
            return folders.first { $0.id == t.folderId }
        }
        return nil
    }
    /// 1.23.26：音乐库文件夹里的视频文件当 MV，单独存，不进歌曲 / 专辑 / 歌手的统计
    @Published var mvs: [MusicTrack] = []

    private var cache: [MusicKind: (tracks: [MusicTrack], albums: [MusicAlbum], artists: [String: [MusicAlbum]])] = [:]
    /// 593 派生列表缓存：artists/OST/最近添加原每次访问全量分组排序+正则判定，
    /// 主页 body/切页帧里反复跑是点击切换卡顿主因；曲库变了随 cache 一起失效
    private var artistsCache593: [MusicArtist]?
    private var ostCache593: [MusicAlbum]?
    private var nonOSTCache643: [MusicAlbum]?
    private var recentCache593: [MusicAlbum]?
    func invalidateDerived593() { cache = [:]; artistsCache593 = nil; ostCache593 = nil; nonOSTCache643 = nil; recentCache593 = nil }
    private var saveTask: Task<Void, Never>?

    /// 音乐库的目录（歌词缓存、收藏 / 歌单、离线缓存等音乐自己的数据也在这里）
    static let dir: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Music", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    /// 音乐库的封面目录（有声书的在 Audiobooks/Covers；按文件名找封面用 coverURL）
    static let coverDir: URL = {
        let d = dir.appendingPathComponent("Covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    /// 这个库自己的目录：音乐 = Music，有声书 = Audiobooks
    let root: URL
    /// 这个库自己的封面目录
    let coversDir: URL
    private let tracksDir: URL
    /// 1.22.91–92 的整库单文件，读到就迁移（只有音乐库有）
    private var legacyFile: URL { root.appendingPathComponent("music.json") }
    private var foldersFile: URL { root.appendingPathComponent("folders.json") }
    var mvFile: URL { root.appendingPathComponent("mvs.json") }

    private struct Saved: Codable { var folders: [MusicFolder]; var tracks: [MusicTrack] }

    /// 后台读完之前为 false（曲库页显示加载中，不会被当成空库）
    @Published private(set) var loaded = false
    /// A5 启动时有库文件解不开：这次不清理孤儿、不覆盖 folders.json 为空
    private var damaged = false
    /// A5 等库从磁盘读完（最多 20 秒）
    func waitLoaded() async { for _ in 0..<80 where !loaded { try? await Task.sleep(nanoseconds: 250_000_000) } }
    /// 每个来源上次写盘的内容指纹，没变就不重写
    private var savedSig: [UUID: UInt64] = [:]

    private init(_ channel: Channel) {
        self.channel = channel
        let fm = FileManager.default
        root = channel == .music ? Self.dir : AudiobookStore.dir
        coversDir = channel == .music ? Self.coverDir : AudiobookStore.coverDir
        tracksDir = root.appendingPathComponent("Tracks", isDirectory: true)
        try? fm.createDirectory(at: tracksDir, withIntermediateDirectories: true)
        let paths = (legacy: legacyFile, folders: foldersFile, tracks: tracksDir, mvs: mvFile)
        Task.detached(priority: .userInitiated) { [self] in
            // 1.23.188：第一次启动新版本时把旧的合在一起的音乐库拆成 音乐 / 有声书 两个库（只做一次，旧文件留备份）
            ChannelSplit.runIfNeeded()
            let r = MusicStore.readAll(paths)
            await MainActor.run {
                let me = self
                // A5 读盘期间已经有的内容（新扫描 / 新加文件夹）和盘上的合并，内存里的优先，不再二选一
                let hf = Set(me.folders.map(\.id)), ht = Set(me.tracks.map(\.id)), hm = Set(me.mvs.map(\.id))
                me.folders += r.folders.filter { !hf.contains($0.id) }
                me.tracks += r.tracks.filter { !ht.contains($0.id) }
                me.savedSig = r.sig
                me.mvs += r.mvs.filter { !hm.contains($0.id) }
                me.damaged = r.damaged
                me.loaded = true
                MusicOffline.shared.reindex()
                if !r.damaged { me.purgeOrphans() }          // A5 解码失败绝不清理
                // 1.23.33：已导入的歌按新规则重算专辑分组（不重扫网盘），旧 key 上的设置迁到新 key（有声书库没有音乐文件夹，不跑）
                let regrouped = me.applyGrouping()
                // 1.23.47：散装文件夹里被同一张图「乱套」的封面清掉，重新读取标签后换成歌曲自带封面
                var all = me.tracks
                let fixed = MusicStore.dropMixedFolderCovers(&all)
                if fixed > 0 { me.tracks = all }
                if r.migrated || regrouped || fixed > 0 { me.save() }
                if me.isBooks { ChannelSplit.cleanMusicHistory() }
            }
        }
    }

    /// A5 damaged = 有文件在但解不开（≠ 不存在）：这次启动不做任何清理
    private nonisolated static func readAll(_ paths: (legacy: URL, folders: URL, tracks: URL, mvs: URL)) -> (folders: [MusicFolder], tracks: [MusicTrack], sig: [UUID: UInt64], migrated: Bool, mvs: [MusicTrack], damaged: Bool) {
        let dec = JSONDecoder()
        var damaged = false
        let mvd = try? Data(contentsOf: paths.mvs)
        let mvs = mvd.flatMap { try? dec.decode([MusicTrack].self, from: $0) } ?? []
        if mvd != nil, mvs.isEmpty, (try? dec.decode([MusicTrack].self, from: mvd!)) == nil { damaged = true }
        if let d = try? Data(contentsOf: paths.legacy), let s = try? dec.decode(Saved.self, from: d) {
            try? FileManager.default.removeItem(at: paths.legacy)
            return (s.folders, s.tracks, [:], true, mvs, damaged)
        }
        let fd = try? Data(contentsOf: paths.folders)
        let fdec = fd.flatMap { try? dec.decode([MusicFolder].self, from: $0) }
        if fd != nil, fdec == nil { damaged = true }
        let folders = fdec ?? []
        var tracks: [MusicTrack] = []
        var sig: [UUID: UInt64] = [:]
        let names = (try? FileManager.default.contentsOfDirectory(atPath: paths.tracks.path)) ?? []
        for n in names where n.hasSuffix(".json") {
            autoreleasepool {
                guard let id = UUID(uuidString: String(n.dropLast(5))),
                      let d = try? Data(contentsOf: paths.tracks.appendingPathComponent(n)),
                      let t = try? dec.decode([MusicTrack].self, from: d) else { damaged = true; return }
                tracks += t
                sig[id] = SyncDrive.fnv(d)
            }
        }
        return (folders, tracks, sig, false, mvs, damaged)
    }

    /// 按来源分文件写，只重写内容变了的来源
    func save() {
        guard loaded else { return }
        saveTask?.cancel()
        let folders = self.folders, tracks = self.tracks, old = savedSig, mvs = self.mvs
        let foldersFile = self.foldersFile, mvFile = self.mvFile, tracksDir = self.tracksDir, dmg = self.damaged
        saveTask = Task.detached(priority: .utility) { [self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            if Task.isCancelled { return }
            let enc = JSONEncoder()
            if !(folders.isEmpty && dmg), let d = try? enc.encode(folders) { try? d.write(to: foldersFile, options: .atomic) }
            if let d = try? enc.encode(mvs) { try? d.write(to: mvFile, options: .atomic) }
            let groups = Dictionary(grouping: tracks, by: \.sourceId)
            var sig: [UUID: UInt64] = [:]
            for (id, ts) in groups {
                autoreleasepool {
                    guard let d = try? enc.encode(ts) else { return }
                    let h = SyncDrive.fnv(d)
                    sig[id] = h
                    if old[id] != h {
                        try? d.write(to: tracksDir.appendingPathComponent(id.uuidString + ".json"), options: .atomic)
                    }
                }
            }
            for id in old.keys where groups[id] == nil {
                try? FileManager.default.removeItem(at: tracksDir.appendingPathComponent(id.uuidString + ".json"))
            }
            let done = sig
            await MainActor.run { self.savedSig = done }
        }
    }

    // MARK: grouping

    private func build(_ kind: MusicKind = .music) -> (tracks: [MusicTrack], albums: [MusicAlbum], artists: [String: [MusicAlbum]]) {
        if let c = cache[kind] { return c }
        let hidden = BookPrefs.shared.hiddenKeys
        let own = ownerMap()
        // 1.23.188：另一个库里被单独「标记为音乐 / 有声书」的那几本也显示在这边（数据还在原来的库里）
        let marks = isBooks ? BookPrefs.shared.asBook : BookPrefs.shared.asMusic
        let pool = marks.isEmpty ? tracks : tracks + (isBooks ? MusicStore.shared : MusicStore.books).tracks.filter { marks.contains($0.albumKey) }
        let mine = pool.filter { own[$0.id] == $0.folderId && self.kind(of: $0) == kind && (hidden.isEmpty || !hidden.contains($0.albumKey)) }
        var groups: [String: [MusicTrack]] = [:]
        var order: [String] = []
        for t in mine {
            if groups[t.albumKey] == nil { order.append(t.albumKey) }
            groups[t.albumKey, default: []].append(t)
        }
        let albums = order.compactMap { k -> MusicAlbum? in
            guard let ts = groups[k], let f = ts.first else { return nil }
            let sorted = kind == .music ? ts.sorted {
                ($0.disc ?? 1, $0.track ?? 9999, $0.file.name) < ($1.disc ?? 1, $1.track ?? 9999, $1.file.name)
            } : ts.sorted {
                // 有声书 / 播客：按文件名自然顺序（第2集在第10集前面）
                ($0.disc ?? 1) != ($1.disc ?? 1) ? ($0.disc ?? 1) < ($1.disc ?? 1)
                    : $0.file.name.localizedStandardCompare($1.file.name) == .orderedAscending
            }
            return MusicAlbum(id: k, title: f.albumTitle, artist: kind == .music ? ArtistAlias.canon(MusicCoverSearch.cleanArtist(f.albumArtistName)) : f.albumArtistName, cover: ts.first { $0.cover != nil }?.cover, tracks: sorted,
                              year: ts.compactMap(\.year).min())
        }.sorted { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        // 1.23.222 同名不同人：同一名字下专辑的 MusicBrainz 歌手 ID 不同 → 分成两位，名字后加 MusicBrainz 说明
        var albums2 = albums
        if kind == .music {
            func mbid(_ a: MusicAlbum) -> String? {
                let ids = a.tracks.compactMap { $0.mbAlbumArtistId ?? $0.mbArtistId }
                return Dictionary(grouping: ids, by: { $0 }).max { $0.value.count < $1.value.count }?.key
            }
            let byName = Dictionary(grouping: albums.indices, by: { albums[$0].artist })
            for (name, idx) in byName {
                let ids = idx.map { mbid(albums[$0]) }
                guard Set(ids.compactMap { $0 }).count >= 2 else { continue }
                for (k, i) in idx.enumerated() {
                    guard let m = ids[k] else { continue }
                    albums2[i].artist = name + "（" + ArtistAlias.shared.disambiguation(m) + "）"
                }
            }
        }
        let artists = Dictionary(grouping: albums2, by: \.artist)
        let c = (mine, albums2, artists)
        cache[kind] = c
        return c
    }
    var albums: [MusicAlbum] { build().albums }
    /// 1.23.585 全部音乐专辑里的 OST 专辑（主页收藏行 OST 入口只显示这些）
    var ostAlbums585: [MusicAlbum] {
        if let c = ostCache593 { return c }
        let c = albums.filter(\.isOST585); ostCache593 = c; return c
    }
    /// 1.23.643 专辑页只显示非 OST 专辑（OST 只在 OST 页，判定同 isOST585）
    var nonOSTAlbums643: [MusicAlbum] {
        if let c = nonOSTCache643 { return c }
        let c = albums.filter { !$0.isOST585 }; nonOSTCache643 = c; return c
    }
    /// 只算音乐类型文件夹里的歌（有声书、播客、环境音不进专辑 / 歌手 / 歌曲）
    var musicTracks: [MusicTrack] { build().tracks }
    /// 有声书 / 播客 / 环境音：每个子文件夹（专辑名）一本
    func books(_ k: MusicKind) -> [MusicAlbum] {
        let s = MusicStore.store(forKind: k)
        return s === self ? build(k).albums : s.books(k)
    }
    var artists: [MusicArtist] {
        if let c = artistsCache593 { return c }
        let all = build().artists
        // 1.23.222 合唱名（成员都是库里已有的歌手）不单独列出，歌在成员的歌手页里
        let known = ArtistAlias.knownNames(Array(all.keys))
        let c = all.filter { !ArtistAlias.isTrueCollab($0.key, known: known) }
            .map { MusicArtist(name: $0.key, albums: $0.value) }.sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        artistsCache593 = c; return c
    }
    /// 最近添加的专辑在前（旧数据没有时间，按扫描顺序）
    func recentAlbums() -> [MusicAlbum] {
        if let c = recentCache593 { return c }
        var pos: [String: Int] = [:]
        for (i, t) in tracks.enumerated() { pos[t.id] = i }
        func key(_ a: MusicAlbum) -> (Double, Int) {
            (a.tracks.compactMap { $0.added?.timeIntervalSince1970 }.max() ?? 0, a.tracks.compactMap { pos[$0.id] }.max() ?? 0)
        }
        let c = albums.map { ($0, key($0)) }.sorted { $0.1 > $1.1 }.map(\.0)
        recentCache593 = c; return c
    }

    func album(_ id: String) -> MusicAlbum? {
        for k in MusicKind.allCases { if let a = MusicStore.store(forKind: k).build(k).albums.first(where: { $0.id == id }) { return a } }
        return nil
    }

    // MARK: folders

    /// 音乐库或有声书库里有这个文件夹
    func contains(_ s: MediaSource, _ dir: RemoteFile?) -> Bool { MusicStore.folder(s.id, dir) != nil }

    func folderKind(_ s: MediaSource, _ dir: RemoteFile?) -> MusicKind? {
        MusicStore.folder(s.id, dir)?.k
    }

    /// 返回给界面显示的提示。有声书加进有声书库，其他类型加进音乐库；已在另一个库里就改类型（整个文件夹搬过去）
    @discardableResult
    func addFolder(source s: MediaSource, dir: RemoteFile?, kind: MusicKind = .music) -> String {
        ReadChannel.leaveReading(s, dir)     // 1.23.190 加进音乐库 = 移出阅读库
        if let f = MusicStore.folder(s.id, dir), MusicStore.store(for: f) !== self || MusicStore.store(forKind: f.k) !== MusicStore.store(forKind: kind) {
            if f.k != kind { MusicStore.store(for: f).setKind(f, kind); return "已改为「\(kind.title)」" }
            return MusicStore.store(for: f).addFolder(source: s, dir: dir, kind: kind)
        }
        let target = MusicStore.store(forKind: kind)
        if target !== self { return target.addFolder(source: s, dir: dir, kind: kind) }
        if let i = folders.firstIndex(where: { $0.sourceId == s.id && $0.dir?.id == dir?.id }) {
            if folders[i].k != kind {
                folders[i].kind = kind
                save()
                return "已改为「\(kind.title)」"
            }
            let f = folders[i]
            Task { await scan(f) }
            return "已在音乐库里，正在重新扫描"
        }
        let f = MusicFolder(sourceId: s.id, dir: dir, title: dir.map { "\(s.name) · \($0.name)" } ?? "\(s.name) · 全部", kind: kind)
        folders.append(f)
        save()
        Task { await scan(f) }
        return "已添加为「\(kind.title)」，正在扫描"
    }

    func setKind(_ f: MusicFolder, _ k: MusicKind) {
        let owner = MusicStore.store(for: f)
        if owner !== self { owner.setKind(f, k); return }
        guard let i = folders.firstIndex(where: { $0.id == f.id }), folders[i].k != k else { return }
        // 1.23.188：音乐 ⇄ 有声书：文件夹连同已扫到的曲目、封面、本机缓存一起搬到另一个库（不重扫）
        let target = MusicStore.store(forKind: k)
        if target !== self { moveFolder(folders[i], kind: k, to: target); return }
        folders[i].kind = k
        save()
    }

    /// 文件夹搬到另一个库：曲目 / MV 原样带过去，封面复制到那边的封面目录，本机缓存挪到那边的缓存目录
    private func moveFolder(_ f: MusicFolder, kind k: MusicKind, to target: MusicStore) {
        var nf = f
        nf.kind = k
        let ts = tracks.filter { $0.folderId == f.id }
        let ms = mvs.filter { $0.folderId == f.id }
        let fm = FileManager.default
        for c in Set((ts + ms).flatMap { [$0.cover, $0.motionCover, $0.artistMotionCover] }.compactMap { $0 }) where !c.hasPrefix("http") {
            let src = coversDir.appendingPathComponent(c), dst = target.coversDir.appendingPathComponent(c)
            if fm.fileExists(atPath: src.path), !fm.fileExists(atPath: dst.path) { try? fm.copyItem(at: src, to: dst) }
        }
        folders.removeAll { $0.id == f.id }
        tracks.removeAll { $0.folderId == f.id }
        mvs.removeAll { $0.folderId == f.id }
        save()
        target.folders.append(nf)
        target.tracks.append(contentsOf: ts)
        target.mvs.append(contentsOf: ms)
        target.applyGrouping()
        target.save()
        MusicOffline.shared.relocate(ts)
        regroup()
    }

    /// 已移除的文件夹：正在进行的扫描 / 读标签看到就立刻停，不再写回
    private var removedFolders: Set<UUID> = []
    private func stopped(_ id: UUID) -> Bool { removedFolders.contains(id) || !folders.contains { $0.id == id } }

    /// 有声书「编辑标签」：书名 / 作者 / 演播 / 年份，之后读标签不覆盖。返回新的书 id
    @discardableResult
    func editBook(_ id: String, title: String, author: String, narrator: String, year: Int?) -> String {
        if let o = MusicStore.store(ofAlbum: id), o !== self { return o.editBook(id, title: title, author: author, narrator: narrator, year: year) }
        var all = tracks
        var newKey = id
        var members: [String] = []
        for j in all.indices where all[j].albumKey == id {
            all[j].album = title
            all[j].albumArtist = author
            if !narrator.isEmpty { all[j].artist = narrator }
            all[j].year = year
            all[j].metaManual = true
            all[j].clearGroup()
            members.append(all[j].id)
            newKey = all[j].albumKey
        }
        tracks = all
        // 1.23.33：音乐专辑按新规则重新归并，设置从旧 key 迁过去
        applyGrouping(before: Dictionary(members.map { ($0, id) }, uniquingKeysWith: { a, _ in a }))
        if let m = members.first, let t = tracks.first(where: { $0.id == m }) { newKey = t.albumKey }
        save()
        if newKey != id {
            // 界面从哪个库读都能跟过去
            for st in MusicStore.stores {
                st.renamedBooks[id] = newKey
                for (k, v) in st.renamedBooks where v == id { st.renamedBooks[k] = newKey }
            }
        }
        MusicPlayer.shared.refreshInfo(tracks.filter { $0.albumKey == newKey })
        return newKey
    }

    /// 有声书单集「编辑标签」：标题 / 演播，之后读标签不覆盖
    func editTrack(_ id: String, title: String, narrator: String) {
        if let o = MusicStore.store(ofTrack: id), o !== self { o.editTrack(id, title: title, narrator: narrator); return }
        guard let j = tracks.firstIndex(where: { $0.id == id }) else { return }
        var t = tracks[j]
        t.title = title
        if !narrator.isEmpty { t.artist = narrator }
        t.metaManual = true
        tracks[j] = t
        save()
        MusicPlayer.shared.refreshInfo([t])
    }

    /// 「删除文件」：只从 App 里移除这本书（网盘上的文件不动；重新扫描也不再出现，可在书架菜单里恢复）
    func removeBookFromApp(_ id: String) {
        if let o = MusicStore.store(ofAlbum: id), o !== self { o.removeBookFromApp(id); return }
        let ids = Set(tracks.filter { $0.albumKey == id }.map(\.id))
        MusicPlayer.shared.drop(ids)
        for t in tracks where ids.contains(t.id) { MusicOffline.shared.remove(t) }
        BookPrefs.shared.update(id) { $0.hidden = true }
        regroup()
    }

    /// 1.23.35：移除音乐库文件夹时，歌一起移出曲库，并清本机缓存、歌词缓存、没人再用的封面，收藏 / 歌单 / 最近播放同步去掉。
    /// 同一个文件同时在外层文件夹里（文件夹套文件夹）也一起移除。
    func removeFolder(_ f: MusicFolder) {
        removeFolders([f])
    }

    func removeFolders(_ fs: [MusicFolder]) {
        guard !fs.isEmpty else { return }
        // 1.23.188：每个文件夹交给它所在的库移除
        let mineOnly = fs.filter { MusicStore.store(for: $0) === self }
        for st in MusicStore.stores where st !== self {
            let theirs = fs.filter { MusicStore.store(for: $0) === st }
            if !theirs.isEmpty { st.removeFolders(theirs) }
        }
        let fs = mineOnly
        guard !fs.isEmpty else { return }
        let ids = Set(fs.map(\.id))
        removedFolders.formUnion(ids)
        let files = Set(tracks.filter { ids.contains($0.folderId) }.map { $0.sourceId.uuidString + ":" + $0.file.id })
        let gone = Set(tracks.filter { ids.contains($0.folderId) || files.contains($0.sourceId.uuidString + ":" + $0.file.id) }.map(\.id))
        let goneMV = mvs.filter { ids.contains($0.folderId) }
        folders.removeAll { ids.contains($0.id) }
        MusicPlayer.shared.drop(gone.union(goneMV.map(\.id)))
        for t in goneMV {
            MusicOffline.shared.remove(t)
            if let c = t.cover, !c.hasPrefix("http") { try? FileManager.default.removeItem(at: coversDir.appendingPathComponent(c)) }
        }
        mvs.removeAll { ids.contains($0.folderId) }
        purgeDeleted(gone)      // 写盘在里面
        save()
    }

    /// 文件源被删掉：它的音乐库文件夹一起移除
    func removeSource(_ id: UUID) {
        for st in MusicStore.stores { st.removeFolders(st.folders.filter { $0.sourceId == id }) }
    }

    /// 启动时：文件源已经不在的音乐库文件夹清掉（以前删文件源不会连带删音乐）
    private func purgeOrphans() {
        guard SourceStore.shared.restored else { return }
        let live = Set(SourceStore.shared.sources.map(\.id))
        let orphans = folders.filter { !live.contains($0.sourceId) }
        if !orphans.isEmpty { removeFolders(orphans) }
        // 文件夹已不在、却还留在曲库里的歌
        let fids = Set(folders.map(\.id))
        let stray = Set(tracks.filter { !fids.contains($0.folderId) && !RadioStore.isRadio($0) }.map(\.id))
        if !stray.isEmpty { purgeDeleted(stray) }
    }

    // 881 扫库忙排队重试：rescanAll / 单文件夹 scan 撞上正在扫的不再丢弃，
    // 记待扫（rescanAll 模式合并、full 胜；单文件夹按 id 去重），当前扫描收尾时自动接着扫。
    private var pendingRescanAll881: MusicScanMode?
    private var pendingFolderScans881: [UUID: (folder: MusicFolder, mode: MusicScanMode)] = [:]
    private var rescanAllRunning881 = false

    private func queueRescanAll881(_ mode: MusicScanMode) {
        pendingRescanAll881 = (pendingRescanAll881 == .full || mode == .full) ? .full : .newOnly
        lastResult = "正在扫描，扫完自动重扫"
    }

    /// 当前扫描收尾后接着扫排队项（rescanAll 优先，它覆盖单文件夹）；文件夹已被移除的不扫
    private func drainPendingScans881() {
        guard scanning == nil else { return }
        if let mode = pendingRescanAll881, !rescanAllRunning881 {
            pendingRescanAll881 = nil
            Task { await rescanAll(mode) }
            return
        }
        // 排队期间文件夹被移除的直接丢弃，不扫回已删文件夹
        pendingFolderScans881 = pendingFolderScans881.filter { pair in folders.contains { $0.id == pair.key } }
        guard !rescanAllRunning881, let next = pendingFolderScans881.first else { return }
        pendingFolderScans881[next.key] = nil
        let item = next.value
        Task { await scan(item.folder, mode: item.mode) }
    }

    func rescanAll(_ mode: MusicScanMode = .newOnly) async {
        guard scanning == nil, !rescanAllRunning881 else { queueRescanAll881(mode); return }
        rescanAllRunning881 = true
        var sum = MusicScanTally()
        for f in folders { if let t = await scan(f, mode: mode, fromRescanAll881: true) { sum = sum + t } }
        rescanAllRunning881 = false
        lastResult = (mode == .full ? "完整重扫完成：" : "扫描新歌完成：") + sum.text
        drainPendingScans881()   // 881 期间排队的重扫/单文件夹接着扫，不丢
    }

    /// 只重扫某一类（有声书页用）
    func rescan(kind: MusicKind) async {
        let st = MusicStore.store(forKind: kind)
        if st !== self { await st.rescan(kind: kind); return }
        for f in folders where f.k == kind { await scan(f) }
    }

    /// 文件内容是否变了：有哈希比哈希，否则比大小、修改时间（旧数据没有的字段不算变）
    nonisolated static func fileChanged(_ a: RemoteFile, _ b: RemoteFile) -> Bool {
        if let x = a.meta["hash"], let y = b.meta["hash"], !x.isEmpty, !y.isEmpty { return x != y }
        if a.size > 0, b.size > 0, a.size != b.size { return true }
        if let x = a.meta["mtime"], let y = b.meta["mtime"], x != y { return true }
        return false
    }

    /// 文件夹修改时间可靠的来源（新增 / 删除直接子项时会变）：只有本机文件。网盘的文件夹时间不可靠，照样列目录，只是不重读没变的文件
    nonisolated static func reliableDirTime(_ k: SourceKind) -> Bool { k == .local }

    // MARK: scanning

    @discardableResult
    func scan(_ folder: MusicFolder, mode: MusicScanMode = .newOnly, fromRescanAll881: Bool = false) async -> MusicScanTally? {
        let st = MusicStore.store(for: folder)
        if st !== self { return await st.scan(folder, mode: mode, fromRescanAll881: fromRescanAll881) }
        await waitLoaded()                       // A5 库没读完不扫，免得扫描结果和读盘结果互相覆盖
        // 881 库没读完/正忙/rescanAll 进行中（外部单扫）：排队等收尾自动扫，不再丢弃
        // （addFolder 登记后触发的扫描撞忙被丢，导入的歌就一直不出现）
        guard loaded else {
            pendingFolderScans881[folder.id] = (folder, mode)
            lastResult = "曲库还在读取，读完自动扫描"
            return nil
        }
        guard scanning == nil, fromRescanAll881 || !rescanAllRunning881 else {
            let old = pendingFolderScans881[folder.id]
            pendingFolderScans881[folder.id] = (folder, (old?.mode == .full || mode == .full) ? .full : .newOnly)
            lastResult = "正在扫描，扫完自动接着扫「\(folder.title)」"
            return nil
        }
        guard let s = SourceStore.shared.source(folder.sourceId) else {
            lastResult = "文件源已删除"; drainPendingScans881(); return nil   // 881 别让排队项卡在这一项后面
        }
        let p = SourceStore.shared.provider(for: s)
        activeKind = folder.k
        scanning = folder.title
        defer { scanning = nil; drainPendingScans881() }
        do {
            var found: [MusicTrack]
            var foundMV: [MusicTrack] = []
            var newStamps: [String: String]? = nil
            var skipped: Set<String> = []
            var artistMotionByDir596: [String: String] = [:]   // 596 歌手文件夹动态海报：目录键 → Covers 文件名
            var artistTallDirs596: Set<String> = []            // 596 目录里放的是 tall 版动态文件（歌曲直接在歌手文件夹时算歌手海报）
            if let e = p as? EmbyProvider {
                found = try await e.allAudio(under: folder.dir).map { Self.track(emby: $0, source: s, folder: folder) }
            } else {
                let useStamps = mode == .newOnly && Self.reliableDirTime(s.kind)
                let r = try await crawl(p, source: s, folder: folder, stamps: useStamps ? (folder.stamps ?? [:]) : nil)
                found = r.0
                foundMV = r.1
                newStamps = r.2
                skipped = r.3
                artistMotionByDir596 = r.4
                artistTallDirs596 = r.5
            }
            guard !stopped(folder.id) else { lastResult = "「\(folder.title)」已移除，扫描已停止"; return nil }
            // 没变的末级文件夹没重列：里面的歌原样保留
            if !skipped.isEmpty {
                // A4 子目录也算（列表失败 / 到上限的文件夹整棵保留）；已读到的不重复加
                func kept(_ d: String?) -> Bool {
                    guard let d else { return false }
                    return skipped.contains(d) || skipped.contains { d.hasPrefix($0.hasSuffix("/") ? $0 : $0 + "/") }
                }
                let have = Set(found.map(\.id)), haveMV = Set(foundMV.map(\.id))
                found += tracks.filter { $0.folderId == folder.id && kept($0.dir) && !have.contains($0.id) }
                foundMV += mvs.filter { $0.folderId == folder.id && kept($0.dir) && !haveMV.contains($0.id) }
            }
            // 897 已入库的动态封面类「MV」下次扫库清掉：增量扫描未重列目录保留的旧条目也过一遍新判定
            foundMV.removeAll { Self.isMVExcluded897($0.file, dirNames: ($0.dir ?? "").split(separator: "/").map(String.init)) }
            // 596 歌手文件夹动态海报：按曲目所在目录的祖先目录就近匹配
            // （含增量扫描保留的未重列专辑，歌手文件夹新放的动态文件也能补上）
            if !artistMotionByDir596.isEmpty {
                for i in found.indices {
                    if let m = Self.artistMotion596(dir: found[i].dir, byDir: artistMotionByDir596, tallDirs: artistTallDirs596) {
                        found[i].artistMotionCover = m
                    }
                }
            }
            // keep tags this device already read from the files
            let old = Dictionary(tracks.filter { $0.folderId == folder.id }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let now = Date()
            var tally = MusicScanTally()
            // 移动 / 改名：新出现的文件和消失的文件按 哈希 → 大小+修改时间 → 唯一大小+扩展名 认成同一首
            let foundIds = Set(found.map(\.id))
            var gone = old.values.filter { !foundIds.contains($0.id) && !$0.isCue }
            var remap: [String: String] = [:]
            var remapPairs: [(old: MusicTrack, new: MusicTrack)] = []
            func takeGone(_ t: MusicTrack) -> MusicTrack? {
                guard !t.isCue else { return nil }
                var j: Int?
                if let h = t.file.meta["hash"], !h.isEmpty { j = gone.firstIndex { $0.file.meta["hash"] == h } }
                if j == nil, t.file.size > 0, let m = t.file.meta["mtime"] {
                    j = gone.firstIndex { $0.file.size == t.file.size && $0.file.meta["mtime"] == m }
                }
                if j == nil, t.file.size > 0 {
                    let c = gone.indices.filter { gone[$0].file.size == t.file.size && gone[$0].file.ext == t.file.ext }
                    if c.count == 1 { j = c[0] }
                }
                guard let j else { return nil }
                return gone.remove(at: j)
            }
            let merged = found.map { t -> MusicTrack in
                guard let o = old[t.id] else {
                    if let o = takeGone(t) {
                        // 同一首换了位置：标签、封面、手动修改、加入时间都保留，播放记录 / 收藏跟着换 id
                        var m = o
                        m.id = t.id; m.file = t.file; m.lyrics = t.lyrics; m.dir = t.dir
                        if m.cover == nil { m.cover = t.cover }
                        remap[o.id] = t.id
                        remapPairs.append((o, m))
                        tally.updated += 1
                        return m
                    }
                    var n = t; n.added = now; tally.added += 1; return n
                }
                if Self.fileChanged(o.file, t.file) {
                    tally.updated += 1
                    // 内容变了：重新读标签（手动改过的字段在 merge 里不会被覆盖）
                    var m = o; m.file = t.file; m.lyrics = t.lyrics; m.dir = t.dir
                    m.tagged = false
                    if t.isCue { m.cueStart = t.cueStart; m.cueEnd = t.cueEnd; m.duration = t.duration }
                    return m
                }
                if t.isCue {
                    // 分轨的起止时间以新的 CUE 为准；封面、音量信息、手动刮削的内容保留
                    var n = t
                    n.added = o.added
                    n.cover = o.cover ?? t.cover
                    n.coverManual = o.coverManual
                    n.tagged = o.tagged
                    n.genre = o.genre
                    n.rgTrack = o.rgTrack; n.rgAlbum = o.rgAlbum; n.rgTrackPeak = o.rgTrackPeak; n.rgAlbumPeak = o.rgAlbumPeak
                    if o.metaManual == true {
                        n.title = o.title; n.artist = o.artist; n.album = o.album; n.albumArtist = o.albumArtist
                        n.year = o.year; n.track = o.track; n.disc = o.disc; n.metaManual = true
                    }
                    return n
                }
                guard o.tagged else { var n = t; n.added = o.added; return n }
                var m = o; m.file = t.file; m.lyrics = t.lyrics; m.dir = t.dir
                if folder.k.spoken, o.metaManual != true { m.album = t.album; m.albumArtist = t.albumArtist; m.disc = t.disc }
                if m.cover == nil { m.cover = t.cover }
                return m
            }
            // 594/596 文件夹动态封面/歌手动态海报以本次扫描为准同步
            // （已读标签的旧曲目上面保留旧字段，新放进文件夹的动态文件靠这里补上；
            // 扫描没取到时不清空，避免 115 慢扫/增量保留把已有动态文件抹掉）
            var merged596 = merged
            let foundById596 = Dictionary(found.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            for i in merged596.indices {
                guard let t = foundById596[merged596[i].id] else { continue }
                if let m = t.motionCover { merged596[i].motionCover = m }
                if let m = t.artistMotionCover { merged596[i].artistMotionCover = m }
            }
            tally.removed = gone.count
            tracks.removeAll { $0.folderId == folder.id }
            tracks.append(contentsOf: merged596)
            applyGrouping()
            if !remap.isEmpty {
                MusicUserData.shared.remap(remap)
                // A7 续播进度、最近一集、歌词缓存、音质探测缓存、本机离线缓存一起换 id
                MusicResume.shared.remap(remap)
                MusicOffline.shared.remap(remapPairs)
                let fm = FileManager.default
                var probe = false
                for (o, n) in remap {
                    let a = Lyrics.cacheURL(o), b = Lyrics.cacheURL(n)
                    if fm.fileExists(atPath: a.path), !fm.fileExists(atPath: b.path) { try? fm.moveItem(at: a, to: b) }
                    if let f = AudioProbe.cache[o], AudioProbe.cache[n] == nil { AudioProbe.cache[n] = f; probe = true }
                }
                if probe, let f = AudioProbe.cache.first { AudioProbe.store(f.key, f.value) }
            }
            // MV：读过标签的保留标签里的歌名 / 歌手
            let oldMV = Dictionary(mvs.filter { $0.folderId == folder.id }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let mergedMV = foundMV.map { t -> MusicTrack in
                guard let o = oldMV[t.id] else { var n = t; n.added = now; return n }
                guard o.tagged else { var n = t; n.added = o.added; return n }
                var m = o; m.file = t.file; m.dir = t.dir
                if Self.fileChanged(o.file, t.file) { m.tagged = false }
                if m.cover == nil { m.cover = t.cover }
                return m
            }
            mvs.removeAll { $0.folderId == folder.id }
            mvs.append(contentsOf: mergedMV)
            if let i = folders.firstIndex(where: { $0.id == folder.id }) {
                folders[i].scannedAt = Date()
                if let newStamps { folders[i].stamps = newStamps }
            }
            save()
            lastResult = "「\(folder.title)」" + tally.text
            // 读文件自带的标签（115 风控，不读；播放时再读）。只读新增 / 变了的；完整重扫全部重读（手动改过的不覆盖）
            if s.kind != .pan115, !(p is EmbyProvider) {
                _ = await tagPass(folder, provider: p, force: mode == .full)
                guard !stopped(folder.id) else { return tally }
                await mvTagPass(folder, provider: p)
                guard !stopped(folder.id) else { return tally }
                lastResult = "「\(folder.title)」" + tally.text
            }
            return tally
        } catch {
            lastResult = "扫描失败：\(error.localizedDescription)"
            return nil
        }
    }

    /// stamps 非空 = 增量：修改时间没变的末级文件夹不重列（返回在 skipped 里，调用方保留里面原来的歌）
    private func crawl(_ p: SourceProvider, source s: MediaSource, folder: MusicFolder,
                       stamps: [String: String]? = nil) async throws -> ([MusicTrack], [MusicTrack], [String: String], Set<String>, [String: String], Set<String>) {
        let slow = s.kind == .pan115
        var out: [MusicTrack] = []
        var mvOut: [MusicTrack] = []
        var newStamps: [String: String] = [:]
        var skipped: Set<String> = []
        var artistMotionByDir596: [String: String] = [:]   // 596 每层目录的动态海报（歌手文件夹层用）
        var artistTallDirs596: Set<String> = []
        // (dir, folder names below the music folder)
        var queue: [(RemoteFile?, [String])] = [(folder.dir, [])]
        var listed = 0
        let skipDirs = childFolderDirIds(of: folder)
        while !queue.isEmpty, listed < 20000, !stopped(folder.id) {
            let (dir, names) = queue.removeFirst()
            // 手机发烫时暂停
            while ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue, !stopped(folder.id) {
                scanning = "\(folder.title)（手机太热，暂停中）"
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
            if slow && listed > 0 { try? await Task.sleep(nanoseconds: 1_200_000_000) }      // 115 风控
            let files: [RemoteFile]
            // A4 某个子文件夹临时列不出（限流 / 网络）：当成「没重列」，保留里面原来的歌，不当删除
            do { files = try await p.list(dir) } catch { if listed == 0 { throw error }; skipped.insert(Self.dirKey(names)); continue }
            listed += 1
            if listed % 5 == 0 { scanning = "\(folder.title)（已看 \(listed) 个文件夹，\(out.count) 首）" }
            let subdirs = files.filter { $0.isDir && !$0.name.hasPrefix(".") && !skipDirs.contains($0.id) && ReadDirs.kind(folder.sourceId, $0.id) != .comic }      // 1.23.248 漫画文件夹只归漫画扫描
            if let m = dir?.meta["mtime"], !names.isEmpty, Self.dirKey(names) == "/" + names.joined(separator: "/") {
                newStamps[Self.dirKey(names)] = "\(m)|\(subdirs.isEmpty ? 1 : 0)|\(files.count)"
            }
            for f in subdirs {
                let sub = names + [f.name]
                let key = Self.dirKey(sub)
                // CD1 / Disc 2 这类分碟文件夹和上层共用一个 dir，不跳过
                if let stamps, key == "/" + sub.joined(separator: "/"), let m = f.meta["mtime"], let st = stamps[key], st.hasPrefix("\(m)|1|") {
                    skipped.insert(key); newStamps[key] = st; continue
                }
                queue.append((f, sub))
            }
            // 596 歌手文件夹动态海报：每层目录都认（歌手层通常没有音频、只有专辑子文件夹，
            // 不能等到有音频才记）；tall 版优先，存进 Covers，曲目按祖先目录就近取
            if folder.k == .music, !slow, let mf = Self.motionCoverFile596(files, artist: true),
               let saved = await saveMotion(p, mf) {
                artistMotionByDir596[Self.dirKey(names)] = saved
                let b = Self.motionName897(mf.baseName)
                if b == "tall animated artwork" || b.hasPrefix("tall animated artwork ") {
                    artistTallDirs596.insert(Self.dirKey(names))
                }
            }
            // MV：只在「音乐」类型的文件夹里收视频（单独的 MV 文件夹、和歌混放的都算）
            // 897 动态封面类视频不当 MV：animated artwork 各种命名变体 + 封面目录里的视频
            if folder.k == .music {
                let vids = files.filter { $0.isVideo && !["iso", "strm", "vob"].contains($0.ext) && !Self.isMVExcluded897($0, dirNames: names) }
                if !vids.isEmpty {
                    let imgs: [String: RemoteFile] = slow ? [:] : Dictionary(files.filter { !$0.isDir && FileKinds.image.contains($0.ext) }
                        .map { ($0.baseName.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
                    for v in vids {
                        var t = Self.parseMV(v, names: names, rootName: folder.dir?.name ?? s.name, rootDir: folder.dir?.name)
                        t.dir = Self.dirKey(names)
                        t.id = s.id.uuidString + ":" + v.id
                        t.sourceId = s.id
                        t.folderId = folder.id
                        if let img = imgs[v.baseName.lowercased()], let c = await saveCover(p, img) { t.cover = c }
                        mvOut.append(t)
                    }
                }
            }
            var audio = files.filter(\.isAudio)
            guard !audio.isEmpty else { continue }
            // CUE 整轨：读同目录的 .cue，拆成虚拟分轨，原整轨文件不再单独列出
            var cueTracks: [MusicTrack] = []
            var cueDoneFiles: [RemoteFile] = []
            var cueDone: Set<String> = []          // A14 两个 .cue 指向同一整轨（如 GBK 版 + UTF-8 版）只拆一次
            for cue in files where !cue.isDir && cue.ext == "cue" {
                if slow { try? await Task.sleep(nanoseconds: 1_200_000_000) }
                guard let d = try? await p.fetchData(cue), let text = MusicCue.decode(d), let sheet = MusicCue.parse(text) else {
                    // A4 .cue 这次读不到：保留原来拆好的分轨，整轨文件不单独列出
                    let key = Self.dirKey(names)
                    let prev = tracks.filter { t in t.folderId == folder.id && t.isCue && t.dir == key && audio.contains(where: { a in t.file.id == a.id }) }
                    cueTracks += prev
                    let ids = Set(prev.map(\.file.id))
                    audio.removeAll { ids.contains($0.id) }
                    continue
                }
                var used: Set<String> = []
                for (ct, end) in sheet.ranges() {
                    guard let a = MusicCue.match(ct.file, cue: cue, audio: audio + cueDoneFiles), !cueDone.contains(a.id) else { continue }
                    used.insert(a.id)
                    var t = Self.parse(a, names: names, rootName: folder.dir?.name ?? s.name, rootDir: folder.dir?.name)
                    t.dir = Self.dirKey(names)
                    t.id = s.id.uuidString + ":" + a.id + "#" + String(format: "%02d", ct.number)
                    t.sourceId = s.id
                    t.folderId = folder.id
                    t.title = ct.title?.trimmed.isEmpty == false ? ct.title!.trimmed : "音轨 \(ct.number)"
                    if let v = ct.performer?.trimmed, !v.isEmpty { t.artist = v } else if let v = sheet.performer?.trimmed, !v.isEmpty { t.artist = v }
                    if let v = sheet.title?.trimmed, !v.isEmpty { t.album = v }
                    if let v = sheet.performer?.trimmed, !v.isEmpty { t.albumArtist = v }
                    t.track = ct.number
                    if let n = sheet.disc { t.disc = n }
                    if let y = sheet.year { t.year = y }
                    t.cueStart = ct.start
                    t.cueEnd = end
                    if let end { t.duration = max(0, end - ct.start) }
                    if folder.k.spoken { Self.bookify(&t, names: names, rootName: folder.dir?.name ?? s.name, rootDir: folder.dir?.name) }
                    cueTracks.append(t)
                }
                cueDoneFiles += audio.filter { used.contains($0.id) }
                cueDone.formUnion(used)
                audio.removeAll { used.contains($0.id) }
            }
            let lrcs = Self.lyricFiles(files)
            var cover: String?
            if let c = Self.coverFile(files) { cover = await saveCover(p, c) }
            var motion: String?
            if !slow, let m = Self.motionCoverFile596(files, artist: false) { motion = await saveMotion(p, m) }
            // 和歌曲同名的图片（「01 歌名.jpg」）优先当这首的封面；115 不额外取图
            let sameName: [String: RemoteFile] = slow ? [:] : Dictionary(files.filter { !$0.isDir && FileKinds.image.contains($0.ext) }
                .map { ($0.baseName.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
            for a in audio {
                var t = Self.parse(a, names: names, rootName: folder.dir?.name ?? s.name, rootDir: folder.dir?.name)
                t.dir = Self.dirKey(names)
                t.id = s.id.uuidString + ":" + a.id
                t.sourceId = s.id
                t.folderId = folder.id
                t.cover = cover
                t.coverFolder = cover != nil ? true : nil
                t.motionCover = motion
                t.artistMotionCover = Self.artistMotion596(dir: t.dir, byDir: artistMotionByDir596, tallDirs: artistTallDirs596)
                if let img = sameName[a.baseName.lowercased()], let c = await saveCover(p, img) { t.cover = c; t.coverFolder = nil }
                t.lyrics = Self.lyric(for: a, in: lrcs)
                if folder.k.spoken { Self.bookify(&t, names: names, rootName: folder.dir?.name ?? s.name, rootDir: folder.dir?.name) }
                out.append(t)
            }
            for var t in cueTracks {
                // 881 CUE 分轨按曲名配同目录歌词（精确名优先，其次去曲序号的模糊名；整轨同名歌词不套到每轨）
                t.lyrics = lrcs[t.title.lowercased()] ?? lrcs["~" + Self.lyricKey(t.title)]
                t.motionCover = motion
                t.artistMotionCover = Self.artistMotion596(dir: t.dir, byDir: artistMotionByDir596, tallDirs: artistTallDirs596)
                t.cover = cover
                t.coverFolder = cover != nil ? true : nil
                out.append(t)
            }
        }
        // A4 到了 20000 个文件夹上限还没列完的：保留原来的歌，不删
        for (_, n) in queue { skipped.insert(Self.dirKey(n)) }
        return (out, mvOut, newStamps, skipped, artistMotionByDir596, artistTallDirs596)
    }

    /// 1.23.147：同名 .lrc 先精确匹配，不行再按「去掉曲序号、空格、标点、大小写」后的名字匹配
    /// （「01. 歌名.flac」配「歌名.lrc」、「01 - 歌名.lrc」都算）
    /// 855 同名 .ttml 同等匹配；精确名胜模糊名，同级 .ttml 胜 .lrc
    /// （Apple TTML 多为逐字 + 翻译，比同名逐行 LRC 信息全，用户放进来就是要用它）
    static func lyricFiles(_ files: [RemoteFile]) -> [String: RemoteFile] {
        let lrc = files.filter { !$0.isDir && $0.ext == "lrc" }
        let ttml = files.filter { !$0.isDir && $0.ext == "ttml" }
        var d: [String: RemoteFile] = [:]
        // 低优先级先写、高优先级覆盖；同一趟内同名先到先得
        func pass855(_ list: [RemoteFile], exact: Bool) {
            var seen = Set<String>()
            for f in list {
                let k = exact ? f.baseName.lowercased() : "~" + lyricKey(f.baseName)
                guard exact || k.count > 1, seen.insert(k).inserted else { continue }
                d[k] = f
            }
        }
        pass855(lrc, exact: false)
        pass855(ttml, exact: false)
        pass855(lrc, exact: true)
        pass855(ttml, exact: true)
        return d
    }
    static func lyricKey(_ name: String) -> String {
        var s = name.lowercased().precomposedStringWithCompatibilityMapping
        if let r = s.range(of: #"^\s*(cd\s*\d+\s*[-_.]?\s*)?\d{1,3}\s*[-_.、)）\]]*\s*"#, options: .regularExpression), r.upperBound < s.endIndex { s.removeSubrange(r) }
        return String(s.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) }.map(Character.init))
    }
    static func lyric(for a: RemoteFile, in d: [String: RemoteFile]) -> RemoteFile? {
        d[a.baseName.lowercased()] ?? d["~" + lyricKey(a.baseName)]
    }

    private static func coverFile(_ files: [RemoteFile]) -> RemoteFile? {
        let imgs = files.filter { !$0.isDir && FileKinds.image.contains($0.ext) }
        let preferred = ["cover", "folder", "front", "albumart", "album", "封面"]
        for n in preferred {
            if let f = imgs.first(where: { $0.baseName.lowercased() == n }) { return f }
        }
        return imgs.count == 1 ? imgs[0] : nil
    }

    /// 897 动态封面命名归一：小写、_/-/. 换空格、并空格
    /// （tall_animated_artwork / square-animated-artwork / square animated artwork 同一口径）
    static func motionName897(_ s: String) -> String {
        s.lowercased()
            .replacingOccurrences(of: "_", with: " ")
            .replacingOccurrences(of: "-", with: " ")
            .replacingOccurrences(of: ".", with: " ")
            .split(separator: " ").joined(separator: " ")
    }

    /// 897 动态封面类文件名：cover/folder/front/albumart 等封面名，
    /// 或含 animated/motion/dynamic + artwork/cover/poster 的动态封面命名
    /// （含 tall/square 前缀与编号后缀，如 square animated artwork、animated artwork 1）。
    /// 真 MV 歌名不会是这类命名，不误伤。
    static func isAnimatedArtworkName897(_ base: String) -> Bool {
        let n = motionName897(base)
        if ["cover", "folder", "front", "albumart", "album art", "artwork", "封面", "动态封面"].contains(n) { return true }
        let phrases = ["animated artwork", "animated cover", "animated poster",
                       "motion artwork", "motion cover", "motion poster",
                       "dynamic artwork", "dynamic cover", "动态封面", "动态海报"]
        return phrases.contains { n.contains($0) }
    }

    /// 897 封面目录：目录名本身是 cover/artwork/封面/动态封面类，里面的视频都是封面素材不当 MV
    static func isCoverDir897(_ dirNames: [String]) -> Bool {
        dirNames.contains { name in
            let n = motionName897(name)
            return ["cover", "covers", "artwork", "album art", "animated artwork",
                    "封面", "动态封面", "动态海报"].contains(n) || isAnimatedArtworkName897(name)
        }
    }

    /// 897 MV 排除判定（任意视频扩展名）：动态封面命名，或在封面目录里
    static func isMVExcluded897(_ f: RemoteFile, dirNames: [String]) -> Bool {
        !f.isDir && (isAnimatedArtworkName897(f.baseName) || isCoverDir897(dirNames))
    }

    /// cover.mp4 / folder.mov 之类：专辑动态封面，不当 MV。
    /// 594 加 Apple 动态封面导出名 tall_animated_artwork / animated_artwork；
    /// 897 归一后 square animated artwork 等空格/连字符变体同样认（仍只 mp4/mov/m4v 可当动态封面用）
    static func isMotionCoverFile(_ f: RemoteFile) -> Bool {
        guard !f.isDir, ["mp4", "mov", "m4v"].contains(f.ext) else { return false }
        return isAnimatedArtworkName897(f.baseName)
    }

    /// 594/596 同一文件夹有多个动态文件时挑一个：专辑封面方版优先
    /// （cover > animated_artwork > tall_animated_artwork），歌手海报竖版优先（反过来）
    static func motionCoverFile596(_ files: [RemoteFile], artist: Bool) -> RemoteFile? {
        func rank(_ f: RemoteFile) -> Int {
            let b = motionName897(f.baseName)
            let tall = b == "tall animated artwork" || b.hasPrefix("tall animated artwork ")
            let square = !tall && (b == "animated artwork" || b.hasPrefix("animated artwork ")
                || b == "square animated artwork" || b.hasPrefix("square animated artwork "))
            if artist { return tall ? 0 : square ? 1 : 2 }
            return tall ? 2 : square ? 1 : 0
        }
        return files.filter { isMotionCoverFile($0) }
            .sorted { rank($0) < rank($1) }.first
    }

    /// 596 曲目目录的祖先目录（不含专辑目录本身）里就近找歌手动态海报；
    /// 音乐库根目录也算（整个文件夹就是一位歌手时动态文件放在根层）
    static func artistMotion596(dir: String?, byDir: [String: String], tallDirs: Set<String> = []) -> String? {
        guard let dir, !byDir.isEmpty else { return nil }
        var parts = dir.split(separator: "/").map(String.init)
        while parts.count > 1 {
            parts.removeLast()
            if let m = byDir["/" + parts.joined(separator: "/")] { return m }
        }
        // 歌曲直接放在歌手文件夹里（没有专辑子层）：本层 tall 版动态文件就是歌手海报；
        // 专辑层普通的 cover.mp4 不冒充歌手海报。根层最后兜底（整个文件夹就是一位歌手时）
        if tallDirs.contains(dir), let m = byDir[dir] { return m }
        return byDir["/"]
    }

    private func saveMotion(_ p: SourceProvider, _ f: RemoteFile) async -> String? {
        let name = Hash.md5(p.source.id.uuidString + f.id + "\(f.meta["mtime"] ?? "")") + "." + f.ext
        let url = coversDir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) { return name }
        guard let d = try? await p.fetchData(f), d.count > 1000 else { return nil }
        try? FileManager.default.createDirectory(at: coversDir, withIntermediateDirectories: true)
        return (try? d.write(to: url)) != nil ? name : nil
    }

    private func saveCover(_ p: SourceProvider, _ f: RemoteFile) async -> String? {
        let name = Hash.md5(p.source.id.uuidString + f.id) + ".jpg"
        let url = coversDir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: url.path) { return name }
        guard let d = try? await p.fetchData(f), let img = UIImage(data: d) else { return nil }
        let small = img.preparingThumbnail(of: Self.fit(img.size, 600)) ?? img
        guard let jpg = small.jpegData(compressionQuality: 0.85) else { return nil }
        try? jpg.write(to: url)
        return name
    }

    static func fit(_ s: CGSize, _ m: CGFloat) -> CGSize {
        let k = min(1, m / max(s.width, s.height, 1))
        return CGSize(width: s.width * k, height: s.height * k)
    }

    /// Tags read from the file while playing (title / artist / album / artwork).
    func applyTags(_ id: String, title: String?, artist: String?, album: String?, duration: Double?, artwork: Data?) {
        var t = FileTags()
        t.title = title; t.artist = artist; t.album = album; t.duration = duration; t.art = artwork
        applyTags(id, t, artOverrides: false, persist: true)
    }

    /// artOverrides：标签里的封面替换文件夹里猜的图（手动选的封面不动）。单首（播放时）用。
    func applyTags(_ id: String, _ g: FileTags, artOverrides: Bool, persist: Bool) {
        if let o = MusicStore.store(ofTrack: id), o !== self { o.applyTags(id, g, artOverrides: artOverrides, persist: persist); return }
        guard let i = tracks.firstIndex(where: { $0.id == id }) else { return }
        var t = tracks[i]
        let oldKey = t.albumKey
        var g = g
        if let a = g.art { g.art = Self.shrinkArt(a) }
        Self.merge(&t, g, artOverrides: artOverrides, covers: coversDir)
        guard t != tracks[i] else { return }
        var all = tracks
        all[i] = t
        // 1.23.64：以前这里把这首的专辑名 / 歌手抄给同一分组里还没读过标签的歌；散装文件夹（专辑标签为空）整个文件夹是一组，
        // 播一首就把整个文件夹改成这首的专辑和歌手 →「两张专辑变一张、歌手名错」。现在只给同一子文件夹、同专辑名的歌补封面。
        if t.cover != nil, !t.album.isEmpty {
            for j in all.indices where j != i && all[j].folderId == t.folderId && all[j].dir == t.dir
                && all[j].album == t.album && all[j].cover == nil {
                all[j].cover = t.cover
            }
        }
        let old = tracks[i]
        tracks = all
        // 专辑名 / 歌手 / 专辑艺人等变了：重新归并（以前不重算，groupKey 停在旧组，「前往专辑」跳到别的专辑）
        if old.album != t.album || old.artist != t.artist || old.albumArtist != t.albumArtist
            || old.mbAlbumId != t.mbAlbumId || old.compilation != t.compilation || old.mbAlbumArtistId != t.mbAlbumArtistId {
            applyGrouping(before: [id: oldKey])
            MusicPlayer.shared.refreshInfo(tracks.filter { $0.id == id })
        }
        if persist { save() }
    }

    /// 把标签写进一首歌（不碰 tracks 数组）。g.art 要先用 shrinkArt 缩好。
    private static func merge(_ t: inout MusicTrack, _ g: FileTags, artOverrides: Bool, covers coverDir: URL) {
        if let v = g.rgTrack { t.rgTrack = v }
        if let v = g.rgAlbum { t.rgAlbum = v }
        if let v = g.rgTrackPeak { t.rgTrackPeak = v }
        if let v = g.rgAlbumPeak { t.rgAlbumPeak = v }
        if t.isCue {
            // 分轨的歌名 / 曲序来自 CUE；整轨文件的标签只取封面
            if let jpg = g.art, t.coverManual != true, t.cover == nil || t.coverFolder == true {
                let name = Hash.md5("art:" + t.albumKey) + ".jpg"
                let url = coverDir.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: url.path) || (try? jpg.write(to: url)) != nil { t.cover = name; t.coverFolder = nil }
            }
            t.tagged = true
            return
        }
        if let v = g.genre?.trimmed, !v.isEmpty { t.genre = v }
        if t.metaManual == true {
            if let d = g.duration, d > 0 { t.duration = d }
            t.tagged = true
            return
        }
        if let v = g.title?.trimmed, !v.isEmpty { t.title = v }
        if let v = g.artist?.trimmed, !v.isEmpty { t.artist = v }
        if let v = g.album?.trimmed, !v.isEmpty { t.album = v }
        if let v = g.albumArtist?.trimmed, !v.isEmpty { t.albumArtist = v }
        if let v = g.track, v > 0 { t.track = v }
        if let v = g.disc, v > 0 { t.disc = v }
        if let v = g.year { t.year = v }
        if let d = g.duration, d > 0 { t.duration = d }
        if let v = g.compilation { t.compilation = v }
        if let v = g.mbAlbumId { t.mbAlbumId = v }
        if let v = g.mbArtistId { t.mbArtistId = v }
        if let v = g.mbAlbumArtistId { t.mbAlbumArtistId = v }
        if let v = g.artists { t.artistsTag = v }
        if let jpg = g.art, t.coverManual != true, t.cover == nil || artOverrides || t.coverFolder == true {
            let name = Hash.md5("art:" + t.albumKey) + ".jpg"
            let url = coverDir.appendingPathComponent(name)
            if FileManager.default.fileExists(atPath: url.path) || (try? jpg.write(to: url)) != nil { t.cover = name; t.coverFolder = nil }
        }
        t.tagged = true
    }

    /// 1.23.47：一个子文件夹里放着好几张专辑（散装单曲），文件夹那张图不是它们的封面：
    /// 去掉这些歌上「文件夹猜的封面」（标签封面、同名图、手动封面不动）。返回改了几首。
    @discardableResult
    static func dropMixedFolderCovers(_ all: inout [MusicTrack], folder: UUID? = nil) -> Int {
        var groups: [String: [Int]] = [:]
        for i in all.indices where (folder == nil || all[i].folderId == folder) && all[i].coverManual != true {
            guard let c = all[i].cover, !c.hasPrefix("http") else { continue }
            groups[all[i].folderId.uuidString + "|" + (all[i].dir ?? "") + "|" + c, default: []].append(i)
        }
        var n = 0
        for (_, ids) in groups where ids.count > 1 {
            // 同一张图被不同专辑共用 = 文件夹猜的（标签封面按专辑起名，不会跨专辑共用）
            guard Set(ids.map { all[$0].albumKey }).count >= 2 else { continue }
            for j in ids where all[j].coverFolder == true || folder == nil {
                if all[j].cover == Hash.md5("art:" + all[j].albumKey) + ".jpg" { continue }
                all[j].cover = nil; all[j].coverFolder = true; n += 1
            }
        }
        return n
    }

    /// 封面缩到 600px 的 JPEG（ImageIO 直接出缩略图，不解整张大图），后台线程调用
    nonisolated static func shrinkArt(_ d: Data) -> Data? {
        guard let src = CGImageSourceCreateWithData(d as CFData, nil) else { return nil }
        let opts: [CFString: Any] = [kCGImageSourceCreateThumbnailFromImageAlways: true,
                                     kCGImageSourceThumbnailMaxPixelSize: 600,
                                     kCGImageSourceCreateThumbnailWithTransform: true]
        guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
        return UIImage(cgImage: cg).jpegData(compressionQuality: 0.85)
    }

    /// 读标签批量写回：一次替换整个数组，界面只刷新一次（以前每首都刷新，八千首会卡死）
    private func commitTags(_ batch: [(String, FileTags)], folder: UUID) {
        guard !batch.isEmpty else { return }
        var all = tracks
        var pos: [String: Int] = [:]
        for (i, t) in all.enumerated() where t.folderId == folder { pos[t.id] = i }
        let spoken = (folders.first { $0.id == folder }?.k ?? .music).spoken
        // 1.23.33：同文件夹里多数文件判定的老编码（GBK / Big5），其余老标签也按它重试
        var encCount = folderEnc[folder] ?? [:]
        for (_, g) in batch { if let e = g.legacyEnc { encCount[e, default: 0] += 1 } }
        folderEnc[folder] = encCount
        let major = encCount.max { $0.value < $1.value }?.key
        for (id, g0) in batch {
            guard let i = pos[id] else { continue }
            var g = g0
            if let major { MusicTagReader.redecode(&g, as: major) }
            let keep = (all[i].album, all[i].albumArtist, all[i].disc)
            Self.merge(&all[i], g, artOverrides: false, covers: coversDir)
            // 有声书 / 播客：标签里的专辑名不拆书，仍按文件夹归成一本
            if spoken { all[i].album = keep.0; all[i].albumArtist = keep.1; all[i].disc = keep.2 }
        }   // 文件夹里的封面图优先
        tracks = all
        applyGrouping()
        all = tracks
        Self.dropMixedFolderCovers(&all, folder: folder)
        // 同专辑没读到封面的歌用读到的封面
        var covers: [String: String] = [:]
        for t in all where t.folderId == folder { if let c = t.cover, covers[t.albumKey] == nil { covers[t.albumKey] = c } }
        for i in all.indices where all[i].folderId == folder && all[i].cover == nil {
            if let c = covers[all[i].albumKey] { all[i].cover = c }
        }
        tracks = all
    }

    /// 手动「重新读取标签」
    func readTags(_ folder: MusicFolder) async {
        let st = MusicStore.store(for: folder)
        if st !== self { await st.readTags(folder); return }
        guard scanning == nil else { lastResult = "正在扫描别的文件夹，稍后再试"; return }
        guard let s = SourceStore.shared.source(folder.sourceId) else { lastResult = "文件源已删除"; return }
        guard s.kind != .pan115 else { lastResult = "115 容易风控，不批量读标签；播放时会读这首的标签"; return }
        let p = SourceStore.shared.provider(for: s)
        guard !(p is EmbyProvider) else { lastResult = "Emby / Jellyfin 的标签由服务器提供"; return }
        activeKind = folder.k
        scanning = folder.title
        defer { scanning = nil }
        let n = await tagPass(folder, provider: p, force: true)
        guard !stopped(folder.id) else { return }
        lastResult = n > 0 ? "「\(folder.title)」读到 \(n) 首的标签" : "「\(folder.title)」没读到标签"
    }

    /// 有声书首页「继续读取标签」/ 下拉：这个类型的所有文件夹里还没读过标签的文件接着读（115、Emby 跳过）
    func continueTags(_ kind: MusicKind) async {
        let st = MusicStore.store(forKind: kind)
        if st !== self { await st.continueTags(kind); return }
        guard scanning == nil else { lastResult = "正在扫描或读取标签，稍后再试"; return }
        activeKind = kind
        var total = 0, skipped115 = false
        for f in folders where f.k == kind {
            guard let s = SourceStore.shared.source(f.sourceId) else { continue }
            if s.kind == .pan115 { skipped115 = true; continue }
            let p = SourceStore.shared.provider(for: s)
            if p is EmbyProvider { continue }
            guard tracks.contains(where: { $0.folderId == f.id && !$0.tagged }) else { continue }
            scanning = f.title
            total += await tagPass(f, provider: p, force: false)
            scanning = nil
        }
        lastResult = (total > 0 ? "读到 \(total) 个文件的标签" : "没有需要读取标签的文件") + (skipped115 ? "（115 不批量读）" : "")
    }

    /// 播放页「读取标签」：只读这本书的文件
    func readTags(book: MusicAlbum) async {
        await readTags(tracks: book.tracks, title: "《\(book.title)》")
    }

    /// 1.23.59（用户要求）：专辑 / 有声书内页 ⋯ 和单曲长按菜单的「重新读取标签」，只读这些文件
    func readTags(tracks list: [MusicTrack], title: String) async {
        if let f = list.first, let st = MusicStore.store(folderId: f.folderId), st !== self { await st.readTags(tracks: list, title: title); return }
        guard scanning == nil else { lastResult = "正在扫描或读取标签，稍后再试"; return }
        guard !list.isEmpty else { return }
        activeKind = folders.first(where: { $0.id == list[0].folderId })?.k
        let ids = Set(list.map(\.id))
        var total = 0
        for fid in Set(list.map(\.folderId)) {
            guard let f = folders.first(where: { $0.id == fid }), let s = SourceStore.shared.source(f.sourceId) else { continue }
            guard s.kind != .pan115 else { lastResult = "115 容易风控，不批量读标签"; continue }
            let p = SourceStore.shared.provider(for: s)
            if p is EmbyProvider { continue }
            scanning = title
            total += await tagPass(f, provider: p, force: true, only: ids)
            scanning = nil
        }
        lastResult = total > 0 ? "\(title)读到 \(total) 个文件的标签" : "\(title)没读到标签"
    }

    /// 同时读 2 首（低优先级）；返回读到标签的首数
    /// MV 的标签：只读 MP4 / M4V / MOV 里的歌名和歌手（MKV 等按文件名），一个一个读，不取封面
    private func mvTagPass(_ folder: MusicFolder, provider p: SourceProvider) async {
        let need = mvs.filter { $0.folderId == folder.id && !$0.tagged && ["mp4", "m4v", "mov"].contains($0.file.ext) }
        guard !need.isEmpty else { return }
        var done = 0
        for t in need {
            if stopped(folder.id) { return }
            done += 1
            if done % 5 == 0 { scanning = "\(folder.title)（读取 MV 标签 \(done)/\(need.count)）" }
            let f = t.file
            let g = await MusicTagReader.readSmallArt(p, f, wantArt: false)
            guard let i = mvs.firstIndex(where: { $0.id == t.id }) else { continue }
            mvs[i].tagged = true
            if let v = g?.title?.trimmed, !v.isEmpty { mvs[i].title = v }
            if let v = g?.artist?.trimmed, !v.isEmpty { mvs[i].artist = v }
            if let v = g?.year { mvs[i].year = v }
            if let v = g?.duration, v > 0 { mvs[i].duration = v }
        }
        save()
    }

    private func tagPass(_ folder: MusicFolder, provider p: SourceProvider, force: Bool, only: Set<String>? = nil) async -> Int {
        let need = tracks.filter { $0.folderId == folder.id && (force || !$0.tagged) && (only?.contains($0.id) ?? true) }
        // CUE 分轨共用一个整轨文件：每个文件只读一次，结果给同文件的所有分轨
        var sibs: [String: [String]] = [:]
        var todo: [MusicTrack] = []
        for t in need {
            if sibs[t.file.id] == nil { todo.append(t) }
            sibs[t.file.id, default: []].append(t.id)
        }
        let idsByFirst = Dictionary(todo.map { ($0.id, sibs[$0.file.id] ?? [$0.id]) }, uniquingKeysWith: { a, _ in a })
        guard !todo.isEmpty else { return 0 }
        var done = 0, got = 0
        var pending: [(String, FileTags)] = []
        var lastCommit = Date()
        let fid = folder.id
        await withTaskGroup(of: (String, FileTags?).self) { g in
            var it = todo.makeIterator()
            // 低优先级、同时 2 首；文件夹里已有封面图的歌不取内嵌封面
            for _ in 0..<2 {
                if let t = it.next() { let f = t.file; let id = t.id; let art = t.cover == nil || t.coverFolder == true; g.addTask(priority: .utility) { (id, await MusicTagReader.readSmallArt(p, f, wantArt: art)) } }
            }
            while let (id, tags) = await g.next() {
                if stopped(fid) { g.cancelAll(); break }
                done += 1
                if let tags, !tags.isEmpty {
                    for sid in idsByFirst[id] ?? [id] { pending.append((sid, tags)) }
                    got += 1
                }
                if done % 10 == 0 || done == todo.count { scanning = "\(folder.title)（读取标签 \(done)/\(todo.count)）" }
                // 每 400 首或 15 秒写回一次
                if (pending.count >= 400 || (!pending.isEmpty && Date().timeIntervalSince(lastCommit) > 15)) && !MenuGate.isOpen {
                    commitTags(pending, folder: fid); pending = []; lastCommit = Date()
                }
                if let t = it.next() { let f = t.file; let nid = t.id; let art = t.cover == nil || t.coverFolder == true; g.addTask(priority: .utility) { (nid, await MusicTagReader.readSmallArt(p, f, wantArt: art)) } }
            }
        }
        guard !stopped(fid) else { lastResult = "「\(folder.title)」已移除，读取标签已停止"; return got }
        commitTags(pending, folder: fid)
        folderEnc[fid] = nil
        save()
        return got
    }

    /// 没写专辑艺人的专辑：同一专辑里一半以上的歌是同一位歌手，就把专辑归给他（合唱曲不再拆出新专辑）
    /// 读标签时每个文件夹各种老编码出现的次数
    private var folderEnc: [UUID: [String: Int]] = [:]

    private func inferAlbumArtists(_ folderId: UUID) {
        var all = tracks
        let idx = all.indices.filter { all[$0].folderId == folderId && (all[$0].albumArtist ?? "").isEmpty }
        let byAlbum = Dictionary(grouping: idx) { all[$0].album.lowercased() }
        var changed = false
        for (_, ids) in byAlbum where ids.count > 1 {
            var count: [String: Int] = [:]
            for j in ids {
                for a in all[j].artist.components(separatedBy: CharacterSet(charactersIn: "/&、,，;；")).map({ $0.trimmed }) where !a.isEmpty {
                    count[a, default: 0] += 1
                }
            }
            guard let top = count.max(by: { $0.value < $1.value }), top.value * 2 >= ids.count else { continue }
            let shared = ids.lazy.compactMap { all[$0].cover }.first
            for j in ids {
                all[j].albumArtist = top.key
                if all[j].cover == nil { all[j].cover = shared }
            }
            changed = true
        }
        if changed { tracks = all }
    }

    /// 在线封面：下载后存本机，整张专辑都用它（manual = 手动选的，会替换已有封面）
    func setAlbumCover(_ key: String, from u: URL, manual: Bool) async -> Bool {
        guard let (d, _) = try? await URLSession.shared.data(from: u) else { return false }
        return setAlbumCover(key, data: d, manual: manual)
    }

    func setAlbumCover(_ key: String, data d: Data, manual: Bool) -> Bool {
        if let o = MusicStore.store(ofAlbum: key), o !== self { return o.setAlbumCover(key, data: d, manual: manual) }
        guard let img = UIImage(data: d) else { return false }
        let small = img.preparingThumbnail(of: Self.fit(img.size, 600)) ?? img
        guard let jpg = small.jpegData(compressionQuality: 0.85) else { return false }
        let name = Hash.md5("web:" + key + String(Date().timeIntervalSince1970)) + ".jpg"
        do { try jpg.write(to: coversDir.appendingPathComponent(name)) } catch { return false }
        var changed = false
        for j in tracks.indices where tracks[j].albumKey == key && (manual || tracks[j].cover == nil) {
            tracks[j].cover = name; changed = true
            if manual { tracks[j].coverManual = true }
        }
        if changed { save() }
        return changed
    }

    /// 本次运行里已经自动找过封面的专辑，不重复请求
    var coverTried: Set<String> = []

    // MARK: names → tags

    private static let junk = try! NSRegularExpression(pattern: #"\s*[\[\(【（][^\]\)】）]*(flac|ape|wav|mp3|dsd|dsf|bit|khz|hi-?res|320k|sacd|24-|16-|无损|整轨|分轨|cue)[^\]\)】）]*[\]\)】）]"#, options: [.caseInsensitive])
    private static let discRe = try! NSRegularExpression(pattern: #"^(cd|disc|disk|碟)\s*(\d{1,2})$"#, options: [.caseInsensitive])
    private static let trackRe = try! NSRegularExpression(pattern: #"^(\d{1,3})\s*[\.\-_、．\s]\s*(.+)$"#)
    private static let yearRe = try! NSRegularExpression(pattern: #"^\s*[\[\(]?\d{4}[\]\)]?\s*[\.\-_ ]\s*"#)
    /// 「2.继续爱」前面的序号
    private static let indexRe = try! NSRegularExpression(pattern: #"^\s*\d{1,3}\s*[\.、．_\-]\s*(?=\S)"#)
    /// 「继续爱（2004-07-19)」末尾的日期 / 年份
    private static let dateTailRe = try! NSRegularExpression(pattern: #"\s*[\(（\[【]\s*((?:19|20)\d{2})(?:[\-./年]\d{1,2}(?:[\-./月]\d{1,2}日?)?)?\s*[\)）\]】]\s*$"#)
    /// 只是分类用的文件夹名，不当歌手
    private static let genericDirs: Set<String> = ["专辑", "专辑列表", "全部专辑", "单曲", "合集", "精选", "ep", "eps", "single", "singles", "album", "albums",
                                                    "music", "音乐", "歌曲", "无损", "无损音乐", "flac", "mp3", "ape", "wav", "hi-res", "hires", "cd", "dsd", "live", "现场"]

    static func clean(_ s: String) -> String {
        var t = s
        t = junk.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: "")
        t = yearRe.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: "")
        t = t.replacingOccurrences(of: "_", with: " ").trimmed
        return t.isEmpty ? s : t
    }

    /// 歌所在子文件夹（相对音乐库文件夹）；最后一层是 CD1 / Disc 2 / 碟1 时算到上一层，同一张专辑的各碟归在一起
    static func dirKey(_ names: [String]) -> String {
        var d = names
        if let last = d.last, groups(discRe, last.trimmed) != nil { d.removeLast() }
        return "/" + d.joined(separator: "/")
    }

    private static func groups(_ re: NSRegularExpression, _ s: String) -> [String]? {
        guard let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (1..<m.numberOfRanges).map { i in Range(m.range(at: i), in: s).map { String(s[$0]) } ?? "" }
    }

    /// 有声书 / 播客：音乐库文件夹下的第一层子文件夹是一本书，再往下的「第一季 / 第二季 / 1 / 2」只是分卷，不拆成几本
    static func bookify(_ t: inout MusicTrack, names: [String], rootName: String, rootDir: String?) {
        // 音乐库直接加的是这本书的文件夹（下面就是 Season 1 / 第一季 / 1 …）：书名用库文件夹名
        if names.isEmpty || isVolumeDir(names[0]) {
            t.album = clean(rootName)
            t.albumArtist = "未知歌手"
            t.disc = names.first.flatMap { volumeNumber($0) }
            return
        }
        // 作者只从文件夹名推断：文件名「歌名 - 歌手」会把每首拆成一本（1.23.27）
        var plain = t.file
        plain.name = "x." + t.file.ext
        let book = Self.parse(plain, names: Array(names.prefix(1)), rootName: rootName, rootDir: rootDir)
        t.album = book.album
        t.albumArtist = book.artist
        t.year = book.year ?? t.year
        t.disc = names.count > 1 ? volumeNumber(names[1]) : nil
    }

    /// 「Season 1」「S02」「第一季」「第2部」「卷三」「上部」「1」「CD2」这类分卷文件夹
    static func isVolumeDir(_ name: String) -> Bool {
        let s = name.trimmed.lowercased()
        if s.range(of: #"^\d{1,3}$"#, options: .regularExpression) != nil { return true }
        if s.range(of: #"^(season|s|vol|volume|part|cd|disc|disk)[\s._-]*\d{1,3}$"#, options: .regularExpression) != nil { return true }
        if s.range(of: #"^第?[\d一二两三四五六七八九十]{1,3}\s*[季部卷册篇辑期]"#, options: .regularExpression) != nil { return true }
        return ["上", "中", "下", "上部", "中部", "下部", "上册", "下册", "上卷", "下卷"].contains(s)
    }

    /// 「第二季」「S02」「2」「卷三」→ 2 / 2 / 2 / 3；认不出返回 nil
    static func volumeNumber(_ name: String) -> Int? {
        let s = name.trimmed
        if let r = s.range(of: #"\d{1,3}"#, options: .regularExpression), let n = Int(s[r]) { return n }
        let map: [Character: Int] = ["一": 1, "二": 2, "两": 2, "三": 3, "四": 4, "五": 5, "六": 6, "七": 7, "八": 8, "九": 9, "十": 10]
        var v = 0, cur = 0, found = false
        for ch in s {
            guard let d = map[ch] else { if found { break } else { continue } }
            found = true
            if d == 10 { v += max(cur, 1) * 10; cur = 0 } else { cur = d }
        }
        if s.contains("上") && !found { return 1 }
        if s.contains("中") && !found { return 2 }
        if s.contains("下") && !found { return 3 }
        return found ? v + cur : nil
    }

    static func parse(_ f: RemoteFile, names: [String], rootName: String, rootDir: String? = nil) -> MusicTrack {
        var dirs = names
        var disc: Int?
        if let last = dirs.last, let g = groups(discRe, last.trimmed) { disc = Int(g[1]); dirs.removeLast() }
        var artist: String?
        var album: String
        var year: Int?
        dirs = dirs.filter { !genericDirs.contains($0.trimmed.lowercased()) }
        if let a = dirs.last {
            var c = clean(a)
            c = indexRe.stringByReplacingMatches(in: c, range: NSRange(c.startIndex..., in: c), withTemplate: "")
            if let g = groups(dateTailRe, c) {
                year = Int(g[0])
                c = dateTailRe.stringByReplacingMatches(in: c, range: NSRange(c.startIndex..., in: c), withTemplate: "").trimmed
            }
            if let r = c.range(of: " - ") {
                artist = String(c[..<r.lowerBound]).trimmed
                album = String(c[r.upperBound...]).trimmed
            } else {
                album = c
                if dirs.count >= 2 { artist = clean(dirs[dirs.count - 2]) }
                // 音乐库文件夹本身就是歌手名（何炅/专辑/继续爱）
                else if let r = rootDir?.trimmed, !r.isEmpty, !genericDirs.contains(r.lowercased()), clean(r) != album {
                    artist = clean(r)
                }
            }
        } else {
            album = clean(rootName)
        }
        var title = f.baseName.trimmed
        var track: Int?
        if let g = groups(trackRe, title) { track = Int(g[0]); title = g[1].trimmed }
        if let r = title.range(of: " - ") {
            let left = String(title[..<r.lowerBound]).trimmed, right = String(title[r.upperBound...]).trimmed
            if !right.isEmpty {
                if artist == nil || dirs.isEmpty { artist = left }
                title = right
            }
        }
        var t = MusicTrack(id: f.id, sourceId: UUID(), folderId: UUID(), file: f, title: title, artist: artist ?? "未知歌手", album: album,
                           track: track, disc: disc)
        t.year = year
        return t
    }

    static func track(emby f: RemoteFile, source s: MediaSource, folder: MusicFolder) -> MusicTrack {
        MusicTrack(id: s.id.uuidString + ":" + f.id, sourceId: s.id, folderId: folder.id, file: f, title: f.name,
                   artist: f.meta["artist"].flatMap { $0.isEmpty ? nil : $0 } ?? "未知歌手",
                   album: f.meta["album"].flatMap { $0.isEmpty ? nil : $0 } ?? "未知专辑",
                   track: f.meta["episode"].flatMap(Int.init), disc: f.meta["season"].flatMap(Int.init),
                   duration: f.meta["runtime"].flatMap(Double.init), cover: f.posterURL?.absoluteString, tagged: true)
    }
}
