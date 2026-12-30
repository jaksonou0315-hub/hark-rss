import Foundation
import SwiftUI
import UIKit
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
    var failed933 = 0    // 933 整夹扫描失败数（rescanAll 汇总不再被「完成」覆盖）
    var partial933 = 0   // 933 部分子文件夹没读到 / 超上限的文件夹数
    static func + (a: Self, b: Self) -> Self {
        .init(added: a.added + b.added, updated: a.updated + b.updated, removed: a.removed + b.removed,
              failed933: a.failed933 + b.failed933, partial933: a.partial933 + b.partial933)
    }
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
    /// 973 MV 身份标记：旧数据没有这个字段（nil），判定回退 album=="MV" 哨兵；
    /// 编辑改掉 album 不再丢 MV 身份（parseMV / 入库合并 / 读盘回填时写 true）
    var isMV973: Bool? = nil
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

    private static let ostRe935 = try! NSRegularExpression(pattern: "(?<![A-Za-z])OST(?![A-Za-z])", options: [.caseInsensitive])
    private static func isOSTText585(_ s: String) -> Bool {
        if s.isEmpty { return false }
        let cn = ["原声", "影视配乐", "电影配乐", "电视剧配乐", "动漫配乐", "动画配乐"]
        if cn.contains(where: { s.contains($0) }) { return true }
        let lower = s.lowercased()
        if lower.contains("soundtrack") || lower.contains("o.s.t") { return true }
        // OST 必须是独立词（前后不是英文字母），防 Lost/Ghost/Cost 误判
        // 935 预编译正则：原 range(of:.regularExpression) 每张专辑每字段现编译
        return ostRe935.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil
    }
}

struct MusicArtist: Identifiable {
    var id: String { name }
    var name: String
    var albums: [MusicAlbum]
}

/// 935 派生结果（专辑/歌手分组）快照与结果：纯函数后台算，切页不再主线程同步重建 5000 首分组排序
struct MusicDerived935 {
    var tracks: [MusicTrack]
    var albums: [MusicAlbum]
    var artists: [String: [MusicAlbum]]
    var albumById: [String: MusicAlbum]
}
struct MusicDerivedSnapshot935 {
    var kind: MusicKind
    var pool: [MusicTrack]
    var owners: [String: UUID]?
    var allFolders: [MusicFolder]
    var allTracks: [MusicTrack]
    var kindMap: [UUID: MusicKind]
    var asMusic: Set<String>
    var asBook: Set<String>
    var hidden: Set<String>
    var aliasMap: [String: String]
    var disambs: [String: String]
    var ownTracks: [MusicTrack]
    var isBooks: Bool
}
struct MusicPrewarm935 {
    var owners: [String: UUID]
    var derived: MusicDerived935
    var artists: [MusicArtist]?
    var ost: [MusicAlbum]?
    var nonOST: [MusicAlbum]?
    var recent: [MusicAlbum]?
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
    private(set) var tracksRevision954 = 0   // 954 曲目版本号：派生缓存键用它，不再每次 body 全量哈希一万首
    @Published var tracks: [MusicTrack] = [] { didSet { tracksRevision954 += 1; idIndexCache = nil; Self.libraryChanged(self); rebuildPinyin(); if !isBooks { ArtistAlias.shared.scheduleAuto(); MusicRegions.shared.schedule() } } }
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
    nonisolated private static func depth(_ f: MusicFolder) -> Int {
        guard let d = f.dir else { return 0 }
        let n = d.path.split(separator: "/").count
        return n > 0 ? n : 1
    }
    private func ownerMap() -> [String: UUID] {
        if let o = Self.owners { return o }
        let o = Self.computeOwners935(folders: MusicStore.allFolders, tracks: MusicStore.allTracks)
        Self.owners = o
        return o
    }
    /// 935 纯函数版归属计算（后台预热与主线程兜底共用，口径不变）：
    /// 同一个文件出现在几个文件夹里时归文件少的那个，一样多再看层级
    nonisolated static func computeOwners935(folders: [MusicFolder], tracks: [MusicTrack]) -> [String: UUID] {
        let dep = Dictionary(folders.map { ($0.id, Self.depth($0)) }, uniquingKeysWith: { a, _ in a })
        var size: [UUID: Int] = [:]
        for t in tracks { size[t.folderId, default: 0] += 1 }
        var o: [String: UUID] = [:]
        o.reserveCapacity(tracks.count)
        var best: [String: (Int, Int)] = [:]
        best.reserveCapacity(tracks.count)
        for t in tracks {
            let n = size[t.folderId] ?? 0, d = dep[t.folderId] ?? 0
            if let b = best[t.id], b.0 < n || (b.0 == n && b.1 >= d) { continue }
            best[t.id] = (n, d); o[t.id] = t.folderId
        }
        return o
    }
    /// 935 合唱拆名纯函数版（与 MusicVideos.artistNames 同口径，供后台派生计算；改一处须同步另一处）
    nonisolated static func artistNames935(_ s: String) -> Set<String> {
        let low = s.lowercased()
        var parts = [low]
        let seps = [" & ", "&", "、", ",", "，", "/", " x ", " feat. ", " feat ", " ft. ", "+"]
        var cur = [low]
        for sep in seps { cur = cur.flatMap { $0.components(separatedBy: sep) } }
        parts += cur
        return Set(parts.map { $0.trimmingCharacters(in: .whitespacesAndNewlines) }.filter { !$0.isEmpty })
    }
    /// 同一个文件在几个文件夹里时，它算在哪个文件夹（跨音乐库和有声书库）
    func owningFolder(of trackId: String) -> UUID? { ownerMap()[trackId] }
    /// 这个文件夹下面又单独加进音乐库的子文件夹（扫描时跳过，交给它自己）
    private func childFolderDirIds(of folder: MusicFolder) -> Set<String> {
        Set(MusicStore.allFolders.filter { $0.id != folder.id && $0.sourceId == folder.sourceId }.compactMap { $0.dir?.id })
    }
    private var kindMap: [UUID: MusicKind] = [:]
    func kind(of t: MusicTrack) -> MusicKind {
        if t.isMV914 { return .music }   // 973 MV 恒音乐口径：搬进有声书夹也不吃书语速/续播/片头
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
    // 949 断点续读：读标签任务持久化（文件夹/总数/已读 id/失败名单），
    // 被杀重进自动接着读，不用用户再点；失败先跳过、整批完自动重试，
    // 还失败保留名单明说，菜单可手动重试。文件在各库 root 下。
    struct TagJob949: Codable {
        var folderId: UUID
        var force: Bool
        var total: Int
        var done: [String]
        var failed: [String: String]
        var reasons986: [String: String]?   // 986 失败原因（旧任务文件无此字段，解码为 nil）
        var finished: Bool
    }
    @Published private(set) var tagJob949: TagJob949?
    private var pendingResume949 = false
    private var tagFailureNote949: String?
    private var lastTagFailures949: [String: String] = [:]
    private var lastTagReasons986: [String: String] = [:]
    /// 986 菜单副题用：失败原因汇总（最多的原因）
    var tagFailureSummary986: String? {
        guard let r = tagJob949?.reasons986, !r.isEmpty else { return nil }
        let top = Dictionary(grouping: r.values, by: { $0 }).max { $0.value.count < $1.value.count }
        return top.map { "\($0.key) \($0.value.count) 首" }
    }
    // 987 失败标签区块/列表页数据：只读 986 真实名单，不造数
    struct FailedTag987: Identifiable {
        var id: String; var name: String; var reason: String; var exists: Bool
    }
    var failedTags987: [FailedTag987] {
        guard let j = tagJob949, !j.failed.isEmpty else { return [] }
        let alive = Set(tracks.filter { $0.folderId == j.folderId }.map(\.id))
        let rows = j.failed.map { (id, name) in
            FailedTag987(id: id, name: name,
                         reason: alive.contains(id) ? (j.reasons986?[id] ?? "读不到") : "文件不存在",
                         exists: alive.contains(id))
        }
        let counts = Dictionary(grouping: rows, by: \.reason).mapValues(\.count)
        return rows.sorted {
            let a = counts[$0.reason] ?? 0, b = counts[$1.reason] ?? 0
            if a != b { return a > b }
            if $0.reason != $1.reason { return $0.reason < $1.reason }
            return $0.name.localizedStandardCompare($1.name) == .orderedAscending
        }
    }
    var failedTagReasons987: [(String, Int)] {
        Dictionary(grouping: failedTags987, by: \.reason).map { ($0.key, $0.value.count) }
            .sorted { $0.1 != $1.1 ? $0.1 > $1.1 : $0.0 < $1.0 }
    }
    /// 987 清理文件已不存在的失败项（只清名单，不删任何文件）
    func cleanupMissingFailedTags987() {
        guard var j = tagJob949 else { return }
        let alive = Set(tracks.filter { $0.folderId == j.folderId }.map(\.id))
        let n = j.failed.keys.filter { !alive.contains($0) }.count
        guard n > 0 else { lastResult = "失败名单里没有已不存在的文件"; return }
        j.failed = j.failed.filter { alive.contains($0.key) }
        j.reasons986 = j.reasons986?.filter { alive.contains($0.key) }
        if j.failed.isEmpty { tagJob949 = nil } else { tagJob949 = j }
        persistTagJob949()
        lastResult = "已清出 \(n) 首文件不存在的失败标签"
    }
    /// 987 单首重试：只读这一首，结果写回名单（成功/终局清出，仍失败更新原因）
    func retryFailedTag987(_ id: String) async {
        guard let job = tagJob949, job.failed[id] != nil,
              let folder = folders.first(where: { $0.id == job.folderId }) else {
            lastResult = "这首已不在失败名单里"; return
        }
        guard tracks.contains(where: { $0.id == id && $0.folderId == folder.id }) else {
            cleanupMissingFailedTags987(); return
        }
        guard scanning == nil else { lastResult = "正在扫描或读取标签，扫完再重试这一首"; return }
        guard let src = SourceStore.shared.source(folder.sourceId), src.kind != .pan115 else {
            lastResult = "文件源不可用，暂时不能重试"; return
        }
        let p = SourceStore.shared.provider(for: src)
        guard !(p is EmbyProvider) else { lastResult = "Emby / Jellyfin 的标签由服务器提供，不用重试"; return }
        activeKind = folder.k
        scanning = "\(folder.title)（重试失败标签 1 首）"
        _ = await tagPass(folder, provider: p, force: true, only: [id], retry949: true)
        scanning = nil
        if var j = tagJob949 {
            if let why = lastTagReasons986[id], lastTagFailures949[id] != nil {
                j.reasons986 = (j.reasons986 ?? [:]).merging([id: why]) { _, new in new }
                tagJob949 = j; persistTagJob949()
                lastResult = "这一首仍读不到：\(why)"
            } else {
                j.failed[id] = nil; j.reasons986?[id] = nil
                if j.failed.isEmpty { tagJob949 = nil } else { tagJob949 = j }
                persistTagJob949()
                lastResult = "这一首标签已处理，清出失败名单"
            }
        }
        drainPendingScans881()
    }
    private var tagJobFile949: URL { root.appendingPathComponent("tag-job949.json") }
    func tagJob949(for folder: MusicFolder) -> TagJob949? {
        guard let j = tagJob949, j.folderId == folder.id else { return nil }
        return j
    }
    private func persistTagJob949() {
        if let j = tagJob949, let d = try? JSONEncoder().encode(j) {
            try? d.write(to: tagJobFile949, options: .atomic)
        } else if tagJob949 == nil {
            try? FileManager.default.removeItem(at: tagJobFile949)
        }
    }
    private func loadTagJob949() {
        if let d = try? Data(contentsOf: tagJobFile949),
           let j = try? JSONDecoder().decode(TagJob949.self, from: d) {
            tagJob949 = j
        }
    }
    /// 949 自动/手动续读入口：未完成任务接着读；已完成但有失败名单则只重试失败的
    func resumeTagJob949(manual949: Bool = false) async {
        guard let job = tagJob949, let folder = folders.first(where: { $0.id == job.folderId }) else {
            if tagJob949 != nil { tagJob949 = nil; persistTagJob949() }
            return
        }
        if job.finished, !manual949 { return }
        guard scanning == nil else {
            pendingResume949 = true
            if manual949 { lastResult = "正在扫描或读取标签，已排队，扫完自动重试失败标签" }
            return
        }
        guard let src = SourceStore.shared.source(folder.sourceId), src.kind != .pan115 else {
            if manual949 { lastResult = "文件源不可用，暂时不能继续读取标签" }
            return
        }
        let p = SourceStore.shared.provider(for: src)
        guard !(p is EmbyProvider) else {
            if manual949 { lastResult = "Emby / Jellyfin 的标签由服务器提供，不用重试" }
            return
        }
        var jobOnly986: Set<String>? = nil
        if job.finished {
            // 986 手动重试只读失败名单本身：先清掉已不在库里的（文件已删/已移走），
            // 进度按失败数计（旧口径 shown/total 是整夹一万首，看着像没动）
            let alive986 = Set(tracks.filter { $0.folderId == folder.id }.map(\.id))
            var j = job
            let pruned986 = j.failed.keys.filter { !alive986.contains($0) }.count
            j.failed = j.failed.filter { alive986.contains($0.key) }
            j.reasons986 = j.reasons986?.filter { alive986.contains($0.key) }
            if j.failed.isEmpty {
                tagJob949 = nil; persistTagJob949()
                if manual949 { lastResult = "失败名单里的 \(pruned986) 首已不在库里（文件已不存在），已清出名单" }
                return
            }
            j.done = []; j.total = j.failed.count; j.finished = false
            jobOnly986 = Set(j.failed.keys)
            tagJob949 = j; persistTagJob949()
            scanning = "\(folder.title)（重试失败标签 0/\(j.total)）"
        }
        activeKind = folder.k
        if scanning == nil { scanning = folder.title }
        let n = await tagPass(folder, provider: p, force: job.force, jobOnly986: jobOnly986)
        scanning = nil
        if !stopped(folder.id) {
            lastResult = "「\(folder.title)」继续读取标签完成，读到 \(n) 首" + (tagFailureNote949.map { "；" + $0 } ?? "")
        }
        drainPendingScans881()
    }
    /// 1.23.50：扫描 / 提示属于哪一类（音乐的只在音乐页显示，有声书的只在有声书页显示…）；nil = 各页都显示
    @Published var activeKind: MusicKind?
    func showsNote(_ k: MusicKind) -> Bool { activeKind == nil || activeKind == k } // 933 nil=各页都显示（原 ==k 把 nil 的错误提示全吞了）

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
        // 947: split hot expression for type-checker (logic unchanged)
        func inSeg947(_ t: MusicTrack) -> Bool {
            guard t.sourceId == s.id else { return false }
            let dp: String = (t.file.meta["dirPath"] ?? "") + "/"
            return dp.contains(seg)
        }
        let hit947: MusicTrack? = tracks.first(where: inSeg947) ?? mvs.first(where: inSeg947)
        if let t = hit947 {
            return folders.first { $0.id == t.folderId }
        }
        return nil
    }
    /// 1.23.26：音乐库文件夹里的视频文件当 MV，单独存，不进歌曲 / 专辑 / 歌手的统计
    @Published var mvs: [MusicTrack] = []

    private var cache: [MusicKind: MusicDerived935] = [:]
    private var derivedGen935 = 0
    private var prewarmTask935: Task<Void, Never>?
    /// 593 派生列表缓存：artists/OST/最近添加原每次访问全量分组排序+正则判定，
    /// 主页 body/切页帧里反复跑是点击切换卡顿主因；曲库变了随 cache 一起失效
    private var artistsCache593: [MusicArtist]?
    private var ostCache593: [MusicAlbum]?
    private var nonOSTCache643: [MusicAlbum]?
    private var recentCache593: [MusicAlbum]?
    func invalidateDerived593() {
        cache = [:]; artistsCache593 = nil; ostCache593 = nil; nonOSTCache643 = nil; recentCache593 = nil
        derivedGen935 += 1
        scheduleDerivedPrewarm935()
    }
    /// 935 派生失效后防抖 600ms 在后台预热主类型分组（音乐库 .music / 有声书库 .audiobook，
    /// 含歌手/OST/最近添加）：切页时缓存已就绪，不再主线程同步重建。
    /// 预热未完成就切页仍走 build() 同步兜底（结果一致，只是慢一次）；代次变了丢弃旧结果。
    private func scheduleDerivedPrewarm935() {
        prewarmTask935?.cancel()
        let gen935 = derivedGen935
        prewarmTask935 = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 600_000_000)
            guard !Task.isCancelled, let self, gen935 == self.derivedGen935 else { return }
            await self.prewarmDerived935(gen: gen935)
        }
    }
    private func derivedSnapshot935(_ kind: MusicKind) -> MusicDerivedSnapshot935 {
        let hidden = BookPrefs.shared.hiddenKeys
        let marks = isBooks ? BookPrefs.shared.asBook : BookPrefs.shared.asMusic
        let other = isBooks ? MusicStore.shared : MusicStore.books
        let pool = marks.isEmpty ? tracks : tracks + other.tracks.filter { marks.contains($0.albumKey) }
        var kindMap = MusicStore.shared.kindMap
        for (k, v) in MusicStore.books.kindMap { kindMap[k] = v }   // kind(of:) 口径：有声书库优先
        let owners = Self.owners
        return MusicDerivedSnapshot935(
            kind: kind, pool: pool, owners: owners,
            allFolders: owners == nil ? MusicStore.allFolders : [],
            allTracks: owners == nil ? MusicStore.allTracks : [],
            kindMap: kindMap, asMusic: BookPrefs.shared.asMusic, asBook: BookPrefs.shared.asBook,
            hidden: hidden, aliasMap: ArtistAlias.shared.map, disambs: ArtistAlias.shared.disambs,
            ownTracks: tracks, isBooks: isBooks)
    }
    private func prewarmDerived935(gen: Int) async {
        let primary: MusicKind = isBooks ? .audiobook : .music
        if cache[primary] != nil, isBooks || (artistsCache593 != nil && ostCache593 != nil && recentCache593 != nil) { return }
        let snap = derivedSnapshot935(primary)
        let result = await Task.detached(priority: .utility) { () -> MusicPrewarm935 in
            let owners = snap.owners ?? MusicStore.computeOwners935(folders: snap.allFolders, tracks: snap.allTracks)
            let derived = MusicStore.buildDerived935(snap, owners: owners)
            var artists: [MusicArtist]?
            var ost: [MusicAlbum]?
            var nonOST: [MusicAlbum]?
            var recent: [MusicAlbum]?
            if !snap.isBooks {
                artists = MusicStore.artistsList935(derived.artists, aliasMap: snap.aliasMap)
                var o: [MusicAlbum] = [], no: [MusicAlbum] = []
                for a in derived.albums { if a.isOST585 { o.append(a) } else { no.append(a) } }
                ost = o; nonOST = no
                recent = MusicStore.recent935(derived.albums, ownTracks: snap.ownTracks)
            }
            return MusicPrewarm935(owners: owners, derived: derived, artists: artists, ost: ost, nonOST: nonOST, recent: recent)
        }.value
        guard gen == derivedGen935 else { return }   // 期间曲库又变了，旧结果丢弃（新一轮已排队）
        if Self.owners == nil { Self.owners = result.owners }
        if cache[primary] == nil { cache[primary] = result.derived }
        if artistsCache593 == nil { artistsCache593 = result.artists }
        if ostCache593 == nil { ostCache593 = result.ost }
        if nonOSTCache643 == nil { nonOSTCache643 = result.nonOST }
        if recentCache593 == nil { recentCache593 = result.recent }
    }
    /// 935 纯函数分组（后台/主线程兜底共用，口径与原 build 一致）：
    /// albumKey 每首只算一次、分组存下标不复制曲目、MBID 多数票单遍计数
    nonisolated static func buildDerived935(_ snap: MusicDerivedSnapshot935, owners: [String: UUID]) -> MusicDerived935 {
        let kind = snap.kind
        func canon935(_ name: String) -> String { snap.aliasMap[name.trimmed.lowercased()] ?? name }
        var mine: [MusicTrack] = []
        var mineKeys: [String] = []
        mine.reserveCapacity(snap.pool.count)
        for t in snap.pool where owners[t.id] == t.folderId {
            let key = t.albumKey
            let k: MusicKind
            if PodcastStore.isPodcast(t) { k = .podcast }
            else {
                let fk = snap.kindMap[t.folderId] ?? .music
                if fk != .music, snap.asMusic.contains(key) { k = .music }
                else if fk == .music, snap.asBook.contains(key) { k = .audiobook }
                else { k = fk }
            }
            guard k == kind, snap.hidden.isEmpty || !snap.hidden.contains(key) else { continue }
            mine.append(t)
            mineKeys.append(key)
        }
        var groups: [String: [Int]] = [:]
        var order: [String] = []
        for (i, key) in mineKeys.enumerated() {
            if groups[key] == nil { order.append(key) }
            groups[key, default: []].append(i)
        }
        var albums: [MusicAlbum] = []
        albums.reserveCapacity(order.count)
        for key in order {
            guard let idx = groups[key], let first = idx.first else { continue }
            let sortedIdx = idx.sorted { a, b in
                let x = mine[a], y = mine[b]
                let dx = x.disc ?? 1, dy = y.disc ?? 1
                if dx != dy { return dx < dy }
                if kind == .music {
                    let tx = x.track ?? 9999, ty = y.track ?? 9999
                    if tx != ty { return tx < ty }
                    return x.file.name < y.file.name
                }
                return x.file.name.localizedStandardCompare(y.file.name) == .orderedAscending
            }
            let f = mine[first]
            var cover: String?
            var year: Int?
            for i in idx {
                if cover == nil { cover = mine[i].cover }
                if let y = mine[i].year { year = year.map { min($0, y) } ?? y }
            }
            albums.append(MusicAlbum(
                id: key, title: f.albumTitle,
                artist: kind == .music ? canon935(MusicCoverSearch.cleanArtist(f.albumArtistName)) : f.albumArtistName,
                cover: cover, tracks: sortedIdx.map { mine[$0] }, year: year))
        }
        albums.sort { $0.title.localizedStandardCompare($1.title) == .orderedAscending }
        // 1.23.222 同名不同人：同一名字下专辑的 MusicBrainz 歌手 ID 不同 → 分成两位，名字后加说明
        if kind == .music {
            func mbid(_ a: MusicAlbum) -> String? {
                var count: [String: Int] = [:]
                var best: String?
                var bestCount = 0
                for t in a.tracks {
                    guard let m = t.mbAlbumArtistId ?? t.mbArtistId else { continue }
                    let c = (count[m] ?? 0) + 1
                    count[m] = c
                    if c > bestCount { bestCount = c; best = m }
                }
                return best
            }
            var byName: [String: [Int]] = [:]
            for (i, a) in albums.enumerated() { byName[a.artist, default: []].append(i) }
            for (name, idx) in byName where idx.count > 1 {
                let ids = idx.map { mbid(albums[$0]) }
                guard Set(ids.compactMap { $0 }).count >= 2 else { continue }
                for (k, i) in idx.enumerated() {
                    guard let m = ids[k] else { continue }
                    let dis = snap.disambs[m].flatMap { $0.isEmpty ? nil : $0 } ?? ("MBID " + String(m.prefix(8)))
                    albums[i].artist = name + "（" + dis + "）"
                }
            }
        }
        var artists: [String: [MusicAlbum]] = [:]
        var albumById: [String: MusicAlbum] = [:]
        albumById.reserveCapacity(albums.count)
        for a in albums {
            artists[a.artist, default: []].append(a)
            if albumById[a.id] == nil { albumById[a.id] = a }
        }
        return MusicDerived935(tracks: mine, albums: albums, artists: artists, albumById: albumById)
    }
    /// 935 歌手列表纯函数版（合唱名过滤口径同 ArtistAlias.isTrueCollab，别名反向索引建一次）
    nonisolated static func artistsList935(_ byName: [String: [MusicAlbum]], aliasMap: [String: String]) -> [MusicArtist] {
        var reverse: [String: Set<String>] = [:]
        for (k, v) in aliasMap { reverse[v.lowercased(), default: []].insert(k) }
        func canon935(_ name: String) -> String { aliasMap[name.trimmed.lowercased()] ?? name }
        var known = Set<String>()
        for n in byName.keys {
            known.insert(n.lowercased())
            let c = canon935(n).lowercased()
            known.formUnion(reverse[c] ?? [])
            known.insert(c)
        }
        func isCollab935(_ name: String) -> Bool {
            let whole = name.lowercased().trimmingCharacters(in: .whitespacesAndNewlines)
            let ps = artistNames935(name).subtracting([whole])
            guard ps.count >= 2 else { return false }
            return ps.allSatisfy { known.contains($0) || known.contains(canon935($0).lowercased()) }
        }
        return byName.filter { !isCollab935($0.key) }
            .map { MusicArtist(name: $0.key, albums: $0.value) }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
    }
    /// 935 最近添加纯函数版（口径同原 recentAlbums）
    nonisolated static func recent935(_ albums: [MusicAlbum], ownTracks: [MusicTrack]) -> [MusicAlbum] {
        var pos: [String: Int] = [:]
        pos.reserveCapacity(ownTracks.count)
        for (i, t) in ownTracks.enumerated() { pos[t.id] = i }
        let keyed = albums.enumerated().map { (offset, a) -> (Int, MusicAlbum, Double, Int) in
            var added: Double?
            var p = 0
            for t in a.tracks {
                if let d = t.added?.timeIntervalSince1970 { added = added.map { max($0, d) } ?? d }
                if let x = pos[t.id], x > p { p = x }
            }
            return (offset, a, added ?? 0, p)
        }
        return keyed.sorted { a, b in
            if a.2 != b.2 { return a.2 > b.2 }
            if a.3 != b.3 { return a.3 > b.3 }
            return a.0 < b.0
        }.map { $0.1 }
    }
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
        // 935 进后台同步刷盘（save 防抖 800ms 窗口内被杀不丢扫描/标签结果）
        NotificationCenter.default.addObserver(forName: UIApplication.didEnterBackgroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { self?.flushSave935() }
        }
        // 941 写盘失败留脏：回前台自动重试（后台重试任务可能被系统挂起）
        NotificationCenter.default.addObserver(forName: UIApplication.willEnterForegroundNotification, object: nil, queue: .main) { [weak self] _ in
            MainActor.assumeIsolated { if let self, self.saveDirty935 { self.save() } }
        }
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
                // 973 mvs.json 里的条目本来就是 MV：回填身份标记，之后编辑 album 不丢身份
                me.mvs += r.mvs.filter { !hm.contains($0.id) }.map { var v = $0; v.isMV973 = true; return v }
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
                // 949 被杀重进自动续读：有未完成读标签任务就接着读，不用用户点
                me.loadTagJob949()
                if let j = me.tagJob949, !j.finished {
                    Task { try? await Task.sleep(nanoseconds: 2_000_000_000); await me.resumeTagJob949() }
                }
            }
        }
    }

    /// A5 damaged = 有文件在但解不开（≠ 不存在）：这次启动不做任何清理
    private nonisolated static func readAll(_ paths: (legacy: URL, folders: URL, tracks: URL, mvs: URL)) -> (folders: [MusicFolder], tracks: [MusicTrack], sig: [UUID: UInt64], migrated: Bool, mvs: [MusicTrack], damaged: Bool) {
        let dec = JSONDecoder()
        var damaged = false
        let mvd = try? Data(contentsOf: paths.mvs)
        let mvs = mvd.flatMap { try? dec.decode([MusicTrack].self, from: $0) } ?? []
        if mvd != nil, mvs.isEmpty, (try? dec.decode([MusicTrack].self, from: mvd!)) == nil {
            damaged = true
            // 941 mvs.json 损坏先备份原件（原无备份无提示，首次 save 空表覆盖）
            let bak = paths.mvs.deletingLastPathComponent()
                .appendingPathComponent("mvs-corrupt-\(PodcastStore.stamp939()).json")
            try? FileManager.default.copyItem(at: paths.mvs, to: bak)
        }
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

    // 935 写盘串行队列：原防抖任务取消只停睡眠段，已在编码/写盘的旧快照可能后完成覆盖新快照
    private static let saveQueue935 = DispatchQueue(label: "music.store.save935", qos: .utility)
    private var saveDirty935 = false
    // 941 写盘代次：flush 同步写完后，更早异步写的完成回调迟到
    // 不许把旧签名盖回 savedSig（会误判已落盘跳过重写）
    private var saveGen941 = 0
    private var appliedGen941 = 0
    private var saveFailToastAt941 = Date.distantPast
    private var saveDebouncePending941 = false   // save() 防抖待发：失败落账不取消它
    /// 按来源分文件写，只重写内容变了的来源。935 防抖合并 + 串行后台写，快照在写时取最新
    func save() {
        guard loaded else { return }
        saveDirty935 = true
        saveDebouncePending941 = true
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 800_000_000)
            guard !Task.isCancelled, let self, self.saveDirty935 else { return }
            self.saveDebouncePending941 = false
            self.saveDirty935 = false
            self.enqueueSave935()
        }
    }
    private func enqueueSave935() {
        saveGen941 += 1
        let gen941 = saveGen941
        let folders = self.folders, tracks = self.tracks, old = savedSig, mvs = self.mvs
        let foldersFile = self.foldersFile, mvFile = self.mvFile, tracksDir = self.tracksDir, dmg = self.damaged
        Self.saveQueue935.async { [weak self] in
            let r941 = Self.writeLibrary935(folders: folders, tracks: tracks, mvs: mvs, old: old,
                                            foldersFile: foldersFile, mvFile: mvFile, tracksDir: tracksDir, damaged: dmg)
            Task { @MainActor [weak self] in self?.applySaveResult941(gen941, r941) }
        }
    }
    /// 941 写盘结果落账：签名只认真写成功的（writeLibrary935 已保证），
    /// 失败留脏+节流提示+30 秒后自动重试（新变更的 save() 会提前重试）；
    /// 过期代次的迟到回调不盖新签名。
    private func applySaveResult941(_ gen941: Int, _ r941: (sig: [UUID: UInt64], ok: Bool)) {
        guard gen941 > appliedGen941 else { return }
        appliedGen941 = gen941
        savedSig = r941.sig
        guard !r941.ok else { return }
        saveDirty935 = true
        // 已有更新的写在排队/防抖待发时由它覆盖重试，不取消其任务
        guard gen941 == saveGen941, !saveDebouncePending941 else { return }
        if Date().timeIntervalSince(saveFailToastAt941) > 60 {
            saveFailToastAt941 = Date()
            MusicToast851.shared.show("音乐库保存失败（存储空间不足？），改动还在内存里，稍后自动重试", seconds: 4)
        }
        saveTask?.cancel()
        saveTask = Task { [weak self] in
            try? await Task.sleep(nanoseconds: 30_000_000_000)
            guard !Task.isCancelled, let self, self.saveDirty935 else { return }
            self.saveDirty935 = false
            self.enqueueSave935()
        }
    }
    /// 935 同步刷盘：等已排队写完成后再写最新快照（进后台用）。
    /// 941 刷盘失败不清脏：原先写前清脏+签名照更新，失败即静默丢改动
    /// 且签名误报已落盘、之后同内容永不重写。
    func flushSave935() {
        guard loaded else { return }
        if !saveDirty935 { Self.saveQueue935.sync {} ; return }   // 等已排队的写落盘
        saveDebouncePending941 = false
        saveTask?.cancel()
        let folders = self.folders, tracks = self.tracks, old = savedSig, mvs = self.mvs
        let foldersFile = self.foldersFile, mvFile = self.mvFile, tracksDir = self.tracksDir, dmg = self.damaged
        saveGen941 += 1
        let gen941 = saveGen941
        var r941: (sig: [UUID: UInt64], ok: Bool) = (old, false)
        Self.saveQueue935.sync {
            r941 = Self.writeLibrary935(folders: folders, tracks: tracks, mvs: mvs, old: old,
                                        foldersFile: foldersFile, mvFile: mvFile, tracksDir: tracksDir, damaged: dmg)
        }
        saveDirty935 = false   // 先清再落账：失败时 applySaveResult941 重新标脏并安排重试
        applySaveResult941(gen941, r941)
    }
    /// 941 返回 (签名表, 全部成功)：签名只在真写成功（或内容未变已在盘上）
    /// 时更新；编码/写盘/删孤儿文件失败保留旧签名并报 ok=false，
    /// 调用方留脏重试，不静默装保存。
    nonisolated private static func writeLibrary935(folders: [MusicFolder], tracks: [MusicTrack], mvs: [MusicTrack],
                                                    old: [UUID: UInt64], foldersFile: URL, mvFile: URL,
                                                    tracksDir: URL, damaged dmg: Bool) -> (sig: [UUID: UInt64], ok: Bool) {
        let enc = JSONEncoder()
        var ok941 = true
        if !(folders.isEmpty && dmg) {
            if let d = try? enc.encode(folders), (try? d.write(to: foldersFile, options: .atomic)) != nil {
            } else { ok941 = false }
        }
        // 941 MV 索引损坏读出空表时不覆盖原件（重扫出 MV 后非空照常写）
        if !(mvs.isEmpty && dmg) {
            if let d = try? enc.encode(mvs), (try? d.write(to: mvFile, options: .atomic)) != nil {
            } else { ok941 = false }
        }
        let groups = Dictionary(grouping: tracks, by: \.sourceId)
        var sig: [UUID: UInt64] = [:]
        for (id, ts) in groups {
            autoreleasepool {
                guard let d = try? enc.encode(ts) else {
                    ok941 = false
                    if let o = old[id] { sig[id] = o }   // 保留旧签名，重试时重新编码比对
                    return
                }
                let h = SyncDrive.fnv(d)
                if old[id] == h {
                    sig[id] = h   // 内容未变、盘上已有，不重写
                } else if (try? d.write(to: tracksDir.appendingPathComponent(id.uuidString + ".json"), options: .atomic)) != nil {
                    sig[id] = h   // 941 真写成功才更新签名
                } else {
                    ok941 = false
                    if let o = old[id] { sig[id] = o }
                }
            }
        }
        for id in old.keys where groups[id] == nil {
            let f941 = tracksDir.appendingPathComponent(id.uuidString + ".json")
            if !FileManager.default.fileExists(atPath: f941.path)
                || (try? FileManager.default.removeItem(at: f941)) != nil {
                // 已删净，签名随之去掉
            } else {
                ok941 = false
                sig[id] = old[id]   // 941 孤儿文件没删掉保留签名，下次重试删除，不让曲目下次启动复活
            }
        }
        return (sig, ok941)
    }

    // MARK: grouping

    /// 935 同步兜底：预热未完成时主线程算（纯函数版，结果与后台一致）
    private func build(_ kind: MusicKind = .music) -> MusicDerived935 {
        if let c = cache[kind] { return c }
        let snap = derivedSnapshot935(kind)
        let c = Self.buildDerived935(snap, owners: snap.owners ?? ownerMap())
        cache[kind] = c
        return c
    }
    var albums: [MusicAlbum] { build().albums }
    /// 935 OST/非 OST 一遍分开同时填两缓存（原各 filter 一遍、isOST 判定跑两遍）
    private func fillOST935() {
        var o: [MusicAlbum] = [], no: [MusicAlbum] = []
        for a in albums { if a.isOST585 { o.append(a) } else { no.append(a) } }
        ostCache593 = o; nonOSTCache643 = no
    }
    /// 1.23.585 全部音乐专辑里的 OST 专辑（主页收藏行 OST 入口只显示这些）
    var ostAlbums585: [MusicAlbum] {
        if let c = ostCache593 { return c }
        fillOST935(); return ostCache593!
    }
    /// 1.23.643 专辑页只显示非 OST 专辑（OST 只在 OST 页，判定同 isOST585）
    var nonOSTAlbums643: [MusicAlbum] {
        if let c = nonOSTCache643 { return c }
        fillOST935(); return nonOSTCache643!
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
        // 1.23.222 合唱名（成员都是库里已有的歌手）不单独列出，歌在成员的歌手页里
        let c = Self.artistsList935(build().artists, aliasMap: ArtistAlias.shared.map)
        artistsCache593 = c; return c
    }
    /// 最近添加的专辑在前（旧数据没有时间，按扫描顺序）
    func recentAlbums() -> [MusicAlbum] {
        if let c = recentCache593 { return c }
        let c = Self.recent935(albums, ownTracks: tracks)
        recentCache593 = c; return c
    }

    func album(_ id: String) -> MusicAlbum? {
        // 935 先查已建缓存的 id 索引；未建时按曲目所在库/类型只建那一类
        // （原依次建四类分组再线性找，冷启动点专辑连建四遍）
        for st in MusicStore.stores {
            for c in st.cache.values { if let a = c.albumById[id] { return a } }
        }
        for st in MusicStore.stores {
            if let t = st.tracks.first(where: { $0.albumKey == id }) {
                let k = st.kind(of: t)
                if let a = MusicStore.store(forKind: k).build(k).albumById[id] { return a }
                break
            }
        }
        for k in MusicKind.allCases { if let a = MusicStore.store(forKind: k).build(k).albumById[id] { return a } }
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
        var coverCopyFail941 = 0
        for c in Set((ts + ms).flatMap { [$0.cover, $0.motionCover, $0.artistMotionCover] }.compactMap { $0 }) where !c.hasPrefix("http") {
            let src = coversDir.appendingPathComponent(c), dst = target.coversDir.appendingPathComponent(c)
            if fm.fileExists(atPath: src.path), !fm.fileExists(atPath: dst.path),
               (try? fm.copyItem(at: src, to: dst)) == nil { coverCopyFail941 += 1 }
        }
        if coverCopyFail941 > 0 {
            // 941 封面没搬过去明说（曲目照常搬，封面会在目标库重新读取时补回）
            MusicToast851.shared.show("\(coverCopyFail941) 张封面没能搬到目标库，重新读取标签可补回", seconds: 4)
        }
        // 935 每表一次发布（原逐表 remove/append 多次 didSet 连发派生失效）
        folders = folders.filter { $0.id != f.id }
        tracks = tracks.filter { $0.folderId != f.id }
        mvs = mvs.filter { $0.folderId != f.id }
        save()
        target.folders = target.folders + [nf]
        target.tracks = target.tracks + ts
        target.mvs = target.mvs + ms
        target.applyGrouping()
        target.save()
        MusicOffline.shared.relocate(ts + ms)   // 973 MV 离线缓存跟着搬库（原只搬音频，MV 标记/文件留在旧目录对不上）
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
        // 973 MV 一并走 purgeDeleted：清离线/歌词/缩略图缓存、收藏/歌单/最近/续播引用，
        // 封面只删没人再用的（原手动删封面会误删同封面歌曲的图，且收藏歌单留孤儿 id）
        purgeDeleted(gone.union(goneMV.map(\.id)))      // 写盘在里面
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
        // 973 文件夹已不在的 MV 同样清（原只清音频，MV 留库/收藏/歌单/最近成孤儿）
        let strayMV973 = Set(mvs.filter { !fids.contains($0.folderId) }.map(\.id))
        if !stray.isEmpty || !strayMV973.isEmpty { purgeDeleted(stray.union(strayMV973)) }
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
        guard !rescanAllRunning881, let next = pendingFolderScans881.first else {
            if pendingResume949 { pendingResume949 = false; Task { await resumeTagJob949() } }
            return
        }
        pendingFolderScans881[next.key] = nil
        let item = next.value
        Task { await scan(item.folder, mode: item.mode) }
    }

    func rescanAll(_ mode: MusicScanMode = .newOnly) async {
        guard scanning == nil, !rescanAllRunning881 else { queueRescanAll881(mode); return }
        rescanAllRunning881 = true
        var sum = MusicScanTally()
        for f in folders {
            if let t = await scan(f, mode: mode, fromRescanAll881: true) { sum = sum + t }
            else { sum.failed933 += 1 }   // 933 单夹失败计入汇总，不被最后的「完成」盖掉
        }
        rescanAllRunning881 = false
        lastResult = (mode == .full ? "完整重扫" : "扫描新歌")
            + (sum.failed933 > 0 ? "结束（\(sum.failed933) 个文件夹失败）：" : "完成：") + sum.text
            + (sum.partial933 > 0 ? "（\(sum.partial933) 个文件夹部分没读到，已保留原有歌曲）" : "")
        drainPendingScans881()   // 881 期间排队的重扫/单文件夹接着扫，不丢
    }

    /// 只重扫某一类（有声书页用）
    func rescan(kind: MusicKind) async {
        let st = MusicStore.store(forKind: kind)
        if st !== self { await st.rescan(kind: kind); return }
        var sum933 = MusicScanTally()
        for f in folders where f.k == kind {
            if let t = await scan(f) { sum933 = sum933 + t } else { sum933.failed933 += 1 }
        }
        // 933 汇总明说失败/部分失败，不让最后一个文件夹的成功盖掉前面的失败
        if sum933.failed933 > 0 || sum933.partial933 > 0 {
            lastResult = "「\(kind.title)」重扫结束：" + sum933.text
                + (sum933.failed933 > 0 ? "（\(sum933.failed933) 个文件夹失败）" : "")
                + (sum933.partial933 > 0 ? "（\(sum933.partial933) 个文件夹部分没读到，已保留原有歌曲）" : "")
        }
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
            var partialNote933: String? = nil   // 933 子目录失败/超上限明说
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
                if r.7 { partialNote933 = "文件夹太多，超过 20000 个上限还没列完，未列到的已保留原有歌曲" }
                else if r.6 > 0 { partialNote933 = "\(r.6) 个子文件夹没读到，已保留里面原有的歌曲" }
            }
            // 973 Emby 不收 MV、非音乐类型文件夹不收 MV：原有 MV 原样保留，
            // 原先 foundMV 为空整夹 MV 被扫没（改类型/Emby 重扫丢 MV 库）
            if (p is EmbyProvider) || folder.k != .music {
                foundMV = mvs.filter { $0.folderId == folder.id }
            }
            guard !stopped(folder.id) else { lastResult = "「\(folder.title)」已移除，扫描已停止"; return nil }
            // 没变的末级文件夹没重列：里面的歌原样保留
            if !skipped.isEmpty {
                // A4 子目录也算（列表失败 / 到上限的文件夹整棵保留）；已读到的不重复加
                // 935 查祖先目录集合代替逐首扫 skipped 前缀（原 O(曲目×跳过目录)），结果按目录缓存
                var keptCache935: [String: Bool] = [:]
                func kept(_ d: String?) -> Bool {
                    guard let d else { return false }
                    if let c = keptCache935[d] { return c }
                    var r = skipped.contains(d) || skipped.contains("/")
                    if !r {
                        var prefix935 = ""
                        for part935 in d.split(separator: "/") {
                            prefix935 += "/" + part935
                            if skipped.contains(prefix935) { r = true; break }
                        }
                    }
                    keptCache935[d] = r
                    return r
                }
                let have = Set(found.map(\.id)), haveMV = Set(foundMV.map(\.id))
                found += tracks.filter { $0.folderId == folder.id && kept($0.dir) && !have.contains($0.id) }
                foundMV += mvs.filter { $0.folderId == folder.id && kept($0.dir) && !haveMV.contains($0.id) }
            }
            // 897 已入库的动态封面类「MV」下次扫库清掉：增量扫描未重列目录保留的旧条目也过一遍新判定
            // 935 封面目录判定按目录缓存（原每支 MV 重拆目录+逐段归一）
            var coverDirCache935: [String: Bool] = [:]
            foundMV.removeAll { mv935 in
                // 973 录像容器（ts/m2ts/mts/tp/trp，电视/相机录像）不算 MV，已入库的下次扫库清掉
                if Self.recordingExts973.contains(mv935.file.ext) { return true }
                if Self.isAnimatedArtworkName897(mv935.file.baseName) { return true }
                let d935 = mv935.dir ?? ""
                if let c = coverDirCache935[d935] { return c }
                let c = Self.isCoverDir897(d935.split(separator: "/").map(String.init))
                coverDirCache935[d935] = c
                return c
            }
            // 596 歌手文件夹动态海报：按曲目所在目录的祖先目录就近匹配
            // （含增量扫描保留的未重列专辑，歌手文件夹新放的动态文件也能补上）
            if !artistMotionByDir596.isEmpty {
                // 935 按目录缓存匹配结果（原逐首拆目录逐级查）
                var motionCache935: [String: String?] = [:]
                for i in found.indices {
                    let d935 = found[i].dir ?? ""
                    let m: String?
                    if let c = motionCache935[d935] { m = c }
                    else {
                        m = Self.artistMotion596(dir: found[i].dir, byDir: artistMotionByDir596, tallDirs: artistTallDirs596)
                        motionCache935[d935] = .some(m)   // nil 结果也缓存（直接赋 nil 会删键）
                    }
                    if let m { found[i].artistMotionCover = m }
                }
            }
            // keep tags this device already read from the files
            let old = Dictionary(tracks.filter { $0.folderId == folder.id }.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            let now = Date()
            var tally = MusicScanTally()
            // 移动 / 改名：新出现的文件和消失的文件按 哈希 → 大小+修改时间 → 唯一大小+扩展名 认成同一首
            let foundIds = Set(found.map(\.id))
            let gone = Array(old.values.filter { !foundIds.contains($0.id) && !$0.isCue })
            var remap: [String: String] = [:]
            var remapPairs: [(old: MusicTrack, new: MusicTrack)] = []
            // 935 改名/移动匹配建索引：原 takeGone 每首新歌线性扫 gone 三遍 + remove(at:) 搬移，
            // 整夹改名时 O(N²)。优先级与原一致：哈希 → 大小+修改时间 → 唯一大小+扩展名；
            // 同键多个候选按 gone 原顺序取第一个未被认领的，唯一性按剩余未认领数判定。
            struct SizeMtime935: Hashable { var size: Int64; var mtime: String }
            struct SizeExt935: Hashable { var size: Int64; var ext: String }
            var byHash935: [String: [Int]] = [:]
            var bySizeMtime935: [SizeMtime935: [Int]] = [:]
            var bySizeExt935: [SizeExt935: [Int]] = [:]
            for (i, g) in gone.enumerated() {
                if let h = g.file.meta["hash"], !h.isEmpty { byHash935[h, default: []].append(i) }
                if g.file.size > 0 {
                    if let m = g.file.meta["mtime"] { bySizeMtime935[SizeMtime935(size: g.file.size, mtime: m), default: []].append(i) }
                    bySizeExt935[SizeExt935(size: g.file.size, ext: g.file.ext), default: []].append(i)
                }
            }
            var sizeExtLeft935 = bySizeExt935.mapValues { $0.count }
            var taken935 = Set<Int>()
            var ptr935: [String: Int] = [:]
            func claim935(_ j: Int) -> MusicTrack {
                taken935.insert(j)
                let g = gone[j]
                if g.file.size > 0 {
                    let k = SizeExt935(size: g.file.size, ext: g.file.ext)
                    sizeExtLeft935[k] = (sizeExtLeft935[k] ?? 1) - 1
                }
                return g
            }
            func firstFree935(_ list: [Int]?, _ ptrKey: String) -> Int? {
                guard let list else { return nil }
                var i = ptr935[ptrKey] ?? 0
                while i < list.count, taken935.contains(list[i]) { i += 1 }
                ptr935[ptrKey] = i
                return i < list.count ? list[i] : nil
            }
            func takeGone(_ t: MusicTrack) -> MusicTrack? {
                guard !t.isCue else { return nil }
                if let h = t.file.meta["hash"], !h.isEmpty,
                   let j = firstFree935(byHash935[h], "h:" + h) { return claim935(j) }
                if t.file.size > 0, let m = t.file.meta["mtime"] {
                    let k = SizeMtime935(size: t.file.size, mtime: m)
                    if let j = firstFree935(bySizeMtime935[k], "m:\(t.file.size):" + m) { return claim935(j) }
                }
                if t.file.size > 0 {
                    let k = SizeExt935(size: t.file.size, ext: t.file.ext)
                    if sizeExtLeft935[k] == 1, let j = firstFree935(bySizeExt935[k], "e:\(t.file.size):" + t.file.ext) {
                        return claim935(j)
                    }
                }
                return nil
            }
            var merged: [MusicTrack] = []
            merged.reserveCapacity(found.count)
            for t in found {
                var result935: MusicTrack
                if let o = old[t.id] {
                    if Self.fileChanged(o.file, t.file) {
                        tally.updated += 1
                        // 内容变了：重新读标签（手动改过的字段在 merge 里不会被覆盖）
                        var m = o; m.file = t.file; m.lyrics = t.lyrics; m.dir = t.dir
                        m.tagged = false
                        if t.isCue { m.cueStart = t.cueStart; m.cueEnd = t.cueEnd; m.duration = t.duration }
                        result935 = m
                    } else if t.isCue {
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
                        result935 = n
                    } else if !o.tagged {
                        var n = t; n.added = o.added; result935 = n
                    } else {
                        var m = o; m.file = t.file; m.lyrics = t.lyrics; m.dir = t.dir
                        if folder.k.spoken, o.metaManual != true { m.album = t.album; m.albumArtist = t.albumArtist; m.disc = t.disc }
                        if m.cover == nil { m.cover = t.cover }
                        result935 = m
                    }
                } else if let o = takeGone(t) {
                    // 同一首换了位置：标签、封面、手动修改、加入时间都保留，播放记录 / 收藏跟着换 id
                    var m = o
                    m.id = t.id; m.file = t.file; m.lyrics = t.lyrics; m.dir = t.dir
                    if m.cover == nil { m.cover = t.cover }
                    remap[o.id] = t.id
                    remapPairs.append((o, m))
                    tally.updated += 1
                    result935 = m
                } else {
                    var n = t; n.added = now; tally.added += 1; result935 = n
                }
                // 594/596 文件夹动态封面/歌手动态海报以本次扫描为准同步（935 并入合并一遍，
                // 原合并后再整表扫一遍 foundById；扫描没取到时不清空）
                if let mc = t.motionCover { result935.motionCover = mc }
                if let mc = t.artistMotionCover { result935.artistMotionCover = mc }
                merged.append(result935)
            }
            let merged596 = merged
            tally.removed = gone.count - taken935.count
            // 935 一次整表发布（原 removeAll+append 两次 didSet，派生失效/拼音/别名/地区全重排两遍）
            var allTracks935 = tracks
            allTracks935.removeAll { $0.folderId == folder.id }
            allTracks935.append(contentsOf: merged596)
            tracks = allTracks935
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
            // 973 重复 MV 去重：同 id（嵌套文件夹重复列到同一文件）只留一条；
            // 内容哈希+大小都相同的同文件副本也只留一条（哈希缺失不判，不误伤同名不同文件）
            var seenMV973 = Set<String>()
            var keptByHash973: [String: String] = [:]
            var dupRemap973: [String: String] = [:]   // 被去重掉的副本 id → 留下那支，收藏/歌单跟着走不留孤儿
            var dedupMV973: [MusicTrack] = []
            for t in foundMV {
                guard seenMV973.insert("id:" + t.id).inserted else { continue }
                if let h = t.file.meta["hash"], !h.isEmpty, t.file.size > 0 {
                    let hk973 = h + ":" + String(t.file.size)
                    if let kept973 = keptByHash973[hk973] {
                        if kept973 != t.id { dupRemap973[t.id] = kept973 }
                        continue
                    }
                    keptByHash973[hk973] = t.id
                }
                dedupMV973.append(t)
            }
            // 973 MV 改名/移动 remap（借音频 takeGone 口径）：新出现的 MV 与消失的 MV
            // 按 哈希 → 大小+修改时间 → 唯一大小+扩展名 认成同一支，收藏/歌单/最近/续播/
            // 离线/歌词缓存/缩略图跟着换 id，不再变孤儿。候选只取本文件夹消失的 MV。
            let foundMVIds973 = Set(dedupMV973.map(\.id))
            var goneMV973 = Array(oldMV.values.filter { !foundMVIds973.contains($0.id) && dupRemap973[$0.id] == nil })
            var mvRemap973: [String: String] = [:]
            var mvRemapPairs973: [(old: MusicTrack, new: MusicTrack)] = []
            func takeGoneMV973(_ t: MusicTrack) -> MusicTrack? {
                func claim973(_ i: Int) -> MusicTrack { goneMV973.remove(at: i) }
                if let h = t.file.meta["hash"], !h.isEmpty,
                   let i = goneMV973.firstIndex(where: { $0.file.meta["hash"] == h }) { return claim973(i) }
                if t.file.size > 0, let mt = t.file.meta["mtime"],
                   let i = goneMV973.firstIndex(where: { $0.file.size == t.file.size && $0.file.meta["mtime"] == mt }) { return claim973(i) }
                if t.file.size > 0 {
                    let same973 = goneMV973.indices.filter { goneMV973[$0].file.size == t.file.size && goneMV973[$0].file.ext == t.file.ext }
                    if same973.count == 1 { return claim973(same973[0]) }
                }
                return nil
            }
            let mergedMV = dedupMV973.map { t -> MusicTrack in
                if let o = oldMV[t.id] {
                    // 973 同名歌词/封面以本次扫描为准更新（原已读标签的 MV 冻结旧关联，
                    // 新放的同名 .lrc/.ttml 和同名图重扫也关联不上）；歌词文件换了/变了
                    // 顺手清歌词缓存，同名文件优先于旧缓存（同 857 TTML 口径扩到 LRC）
                    Self.refreshMVSidecars973(id: t.id, old: o, new: t)
                    guard o.tagged else { var n = t; n.added = o.added; n.isMV973 = true; return n }
                    var m = o; m.file = t.file; m.dir = t.dir; m.lyrics = t.lyrics; m.isMV973 = true
                    if Self.fileChanged(o.file, t.file) {
                        m.tagged = false
                        m.duration = nil   // 973 内容换了旧时长作废，标签/探测重读前不挂错时长牌
                    }
                    // 973 同 id 改名（部分源 id 不变）：歌名/歌手按新文件名重解析并重读标签，
                    // 手动改过的不动；时长同内容保留
                    if o.file.name != t.file.name, o.metaManual != true {
                        m.title = t.title; m.artist = t.artist; m.tagged = false
                    }
                    if let c = t.cover, m.coverManual != true { m.cover = c }
                    return m
                }
                if let o = takeGoneMV973(t) {
                    var m = o
                    m.id = t.id; m.file = t.file; m.dir = t.dir; m.lyrics = t.lyrics; m.isMV973 = true
                    if let c = t.cover, m.coverManual != true { m.cover = c }
                    if o.file.name != t.file.name, o.metaManual != true {
                        m.title = t.title; m.artist = t.artist; m.tagged = false
                    }
                    mvRemap973[o.id] = t.id
                    mvRemapPairs973.append((o, m))
                    return m
                }
                // 973 新入库 MV：同 id 旧歌词缓存可能是删掉又加回来的残留，清掉让同名歌词先生效
                if t.lyrics != nil { Self.clearLyricCache973(t.id) }
                var n = t; n.added = now; n.isMV973 = true; return n
            }
            if !mvRemap973.isEmpty {
                MusicUserData.shared.remap(mvRemap973)
                MusicResume.shared.remap(mvRemap973)
                MusicOffline.shared.remap(mvRemapPairs973)
                let fm973 = FileManager.default
                for (o973, n973) in mvRemap973 {
                    let a973 = Lyrics.cacheURL(o973), b973 = Lyrics.cacheURL(n973)
                    if fm973.fileExists(atPath: a973.path), !fm973.fileExists(atPath: b973.path) { try? fm973.moveItem(at: a973, to: b973) }
                }
                for pair973 in mvRemapPairs973 { MVThumbs.remap973(from: pair973.old, to: pair973.new) }
            }
            if !dupRemap973.isEmpty {
                MusicUserData.shared.remap(dupRemap973)
                MusicResume.shared.remap(dupRemap973)
            }
            var allMVs935 = mvs
            allMVs935.removeAll { $0.folderId == folder.id }
            allMVs935.append(contentsOf: mergedMV)
            // 973 跨文件夹同 id 去重（同一文件同时在外层和内层文件夹）：留刚扫到的这份，
            // 免得 MV 页同 id 两条、收藏/队列 id 冲突
            var seenAllMV973 = Set<String>()
            mvs = Array(allMVs935.reversed().filter { seenAllMV973.insert($0.id).inserted }.reversed())
            if let i = folders.firstIndex(where: { $0.id == folder.id }) {
                var f935 = folders[i]   // 935 一次发布（原两次下标赋值两次 didSet）
                f935.scannedAt = Date()
                if let newStamps { f935.stamps = newStamps }
                folders[i] = f935
            }
            if partialNote933 != nil { tally.partial933 = 1 }
            save()
            lastResult = "「\(folder.title)」" + tally.text + (partialNote933.map { "（\($0)）" } ?? "")
            // 读文件自带的标签（115 风控，不读；播放时再读）。只读新增 / 变了的；完整重扫全部重读（手动改过的不覆盖）
            if s.kind != .pan115, !(p is EmbyProvider) {
                _ = await tagPass(folder, provider: p, force: mode == .full)
                guard !stopped(folder.id) else { return tally }
                await mvTagPass(folder, provider: p)
                guard !stopped(folder.id) else { return tally }
                lastResult = "「\(folder.title)」" + tally.text + (partialNote933.map { "（\($0)）" } ?? "")
            }
            return tally
        } catch {
            lastResult = "「\(folder.title)」扫描失败：\(error.localizedDescription)"
            return nil
        }
    }

    /// stamps 非空 = 增量：修改时间没变的末级文件夹不重列（返回在 skipped 里，调用方保留里面原来的歌）
    private func crawl(_ p: SourceProvider, source s: MediaSource, folder: MusicFolder,
                       stamps: [String: String]? = nil) async throws -> ([MusicTrack], [MusicTrack], [String: String], Set<String>, [String: String], Set<String>, Int, Bool) {
        let slow = s.kind == .pan115
        var out: [MusicTrack] = []
        var mvOut: [MusicTrack] = []
        var newStamps: [String: String] = [:]
        var skipped: Set<String> = []
        var artistMotionByDir596: [String: String] = [:]   // 596 每层目录的动态海报（歌手文件夹层用）
        var artistTallDirs596: Set<String> = []
        // (dir, folder names below the music folder)
        var queue: [(RemoteFile?, [String])] = [(folder.dir, [])]
        var queueHead935 = 0   // 935 队头指针代替 removeFirst（目录多时 O(D²) 搬移）
        var listed = 0
        var failedDirs933 = 0   // 933 子目录列表失败数（原先静默保留，用户以为扫完了）
        let skipDirs = childFolderDirIds(of: folder)
        while queueHead935 < queue.count, listed < 20000, !stopped(folder.id) {
            let (dir, names) = queue[queueHead935]; queueHead935 += 1
            let dirKey935 = Self.dirKey(names)   // 935 本目录只算一次（原每文件/每处重算含正则）
            let rootName935 = folder.dir?.name ?? s.name
            let rootDir935 = folder.dir?.name
            // 手机发烫时暂停
            while ProcessInfo.processInfo.thermalState.rawValue >= ProcessInfo.ThermalState.serious.rawValue, !stopped(folder.id) {
                scanning = "\(folder.title)（手机太热，暂停中）"
                try? await Task.sleep(nanoseconds: 10_000_000_000)
            }
            if slow && listed > 0 { try? await Task.sleep(nanoseconds: 1_200_000_000) }      // 115 风控
            let files: [RemoteFile]
            // A4 某个子文件夹临时列不出（限流 / 网络）：当成「没重列」，保留里面原来的歌，不当删除
            do { files = try await p.list(dir) } catch {
                if listed == 0 { throw error }
                failedDirs933 += 1
                skipped.insert(dirKey935); continue
            }
            listed += 1
            if listed % 5 == 0 { scanning = "\(folder.title)（已看 \(listed) 个文件夹，\(out.count) 首）" }
            let subdirs = files.filter { $0.isDir && !$0.name.hasPrefix(".") && !skipDirs.contains($0.id) && ReadDirs.kind(folder.sourceId, $0.id) != .comic }      // 1.23.248 漫画文件夹只归漫画扫描
            if let m = dir?.meta["mtime"], !names.isEmpty, dirKey935 == "/" + names.joined(separator: "/") {
                newStamps[dirKey935] = "\(m)|\(subdirs.isEmpty ? 1 : 0)|\(files.count)"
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
                artistMotionByDir596[dirKey935] = saved
                let b = Self.motionName897(mf.baseName)
                if b == "tall animated artwork" || b.hasPrefix("tall animated artwork ") {
                    artistTallDirs596.insert(dirKey935)
                }
            }
            // MV：只在「音乐」类型的文件夹里收视频（单独的 MV 文件夹、和歌混放的都算）
            // 897 动态封面类视频不当 MV：animated artwork 各种命名变体 + 封面目录里的视频
            // 935 同目录图片索引只建一次，MV 同名图与歌曲同名图共用（原建两遍）
            var imgs935: [String: RemoteFile]?
            func imageIndex935() -> [String: RemoteFile] {
                if let d = imgs935 { return d }
                let d: [String: RemoteFile] = slow ? [:] : Dictionary(
                    files.filter { !$0.isDir && FileKinds.image.contains($0.ext) }
                        .map { ($0.baseName.lowercased(), $0) }, uniquingKeysWith: { a, _ in a })
                imgs935 = d
                return d
            }
            if folder.k == .music {
                let coverDir935 = Self.isCoverDir897(names)   // 935 每目录判一次（原每支 MV 重判）
                // 973 录像容器不收进 MV（同 iso/strm/vob 口径）；rmvb/wmv/flv 等老 MV 格式保留
                let vids = files.filter { $0.isVideo && !["iso", "strm", "vob"].contains($0.ext) && !Self.recordingExts973.contains($0.ext) && !coverDir935 && !Self.isAnimatedArtworkName897($0.baseName) }
                if !vids.isEmpty {
                    let imgs = imageIndex935()
                    // 961 MV 同名歌词关联：原 MV 入库从不设 t.lyrics、纯 MV 文件夹在 guard audio 前
                    // 就 continue，同名 .lrc/.ttml 永远加载不到（歌词同音乐口径 914）。同音频口径配对。
                    let mvLrcs961 = Self.lyricFiles(files)
                    for v in vids {
                        var t = Self.parseMV(v, names: names, rootName: rootName935, rootDir: rootDir935)
                        t.dir = dirKey935
                        t.id = s.id.uuidString + ":" + v.id
                        t.sourceId = s.id
                        t.folderId = folder.id
                        t.lyrics = Self.lyric(for: v, in: mvLrcs961)
                        if let img = imgs[v.baseName.lowercased()], let c = await saveCover(p, img) { t.cover = c }
                        mvOut.append(t)
                    }
                }
            }
            var audio = files.filter(\.isAudio)
            guard !audio.isEmpty else { continue }
            // CUE 整轨：读同目录的 .cue，拆成虚拟分轨，原整轨文件不再单独列出
            // 935 目录级解析上下文只算一次：专辑/歌手/年份/碟号/书名原每文件重跑整套正则
            let parseCtx935 = Self.dirParse935(names: names, rootName: rootName935, rootDir: rootDir935)
            let bookCtx935 = folder.k.spoken ? Self.bookContext935(names: names, rootName: rootName935, rootDir: rootDir935) : nil
            var cueTracks: [MusicTrack] = []
            var cueDoneFiles: [RemoteFile] = []
            var cueDone: Set<String> = []          // A14 两个 .cue 指向同一整轨（如 GBK 版 + UTF-8 版）只拆一次
            for cue in files where !cue.isDir && cue.ext == "cue" {
                if slow { try? await Task.sleep(nanoseconds: 1_200_000_000) }
                guard let d = try? await p.fetchData(cue), let text = MusicCue.decode(d), let sheet = MusicCue.parse(text) else {
                    // A4 .cue 这次读不到：保留原来拆好的分轨，整轨文件不单独列出
                    let audioIds935 = Set(audio.map(\.id))
                    let prev = tracks.filter { t in t.folderId == folder.id && t.isCue && t.dir == dirKey935 && audioIds935.contains(t.file.id) }
                    cueTracks += prev
                    let ids = Set(prev.map(\.file.id))
                    audio.removeAll { ids.contains($0.id) }
                    continue
                }
                var used: Set<String> = []
                for (ct, end) in sheet.ranges() {
                    guard let a = MusicCue.match(ct.file, cue: cue, audio: audio + cueDoneFiles), !cueDone.contains(a.id) else { continue }
                    used.insert(a.id)
                    var t = Self.parse935(a, ctx: parseCtx935)
                    t.dir = dirKey935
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
                    if let bookCtx935 { Self.applyBook935(&t, ctx: bookCtx935) }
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
            let sameName = imageIndex935()
            let artistMotion935 = Self.artistMotion596(dir: dirKey935, byDir: artistMotionByDir596, tallDirs: artistTallDirs596)
            for (ai935, a) in audio.enumerated() {
                // 935 大目录逐文件解析让出主线程，界面不整段冻结
                if ai935 > 0, ai935 % 200 == 0 { await Task.yield() }
                var t = Self.parse935(a, ctx: parseCtx935)
                t.dir = dirKey935
                t.id = s.id.uuidString + ":" + a.id
                t.sourceId = s.id
                t.folderId = folder.id
                t.cover = cover
                t.coverFolder = cover != nil ? true : nil
                t.motionCover = motion
                t.artistMotionCover = artistMotion935
                if let img = sameName[a.baseName.lowercased()], let c = await saveCover(p, img) { t.cover = c; t.coverFolder = nil }
                t.lyrics = Self.lyric(for: a, in: lrcs)
                if let bookCtx935 { Self.applyBook935(&t, ctx: bookCtx935) }
                out.append(t)
            }
            for var t in cueTracks {
                // 881 CUE 分轨按曲名配同目录歌词（精确名优先，其次去曲序号的模糊名；整轨同名歌词不套到每轨）
                t.lyrics = lrcs[t.title.lowercased()] ?? lrcs["~" + Self.lyricKey(t.title)]
                t.motionCover = motion
                t.artistMotionCover = artistMotion935
                t.cover = cover
                t.coverFolder = cover != nil ? true : nil
                out.append(t)
            }
        }
        // A4 到了 20000 个文件夹上限还没列完的：保留原来的歌，不删（933 超限明说，不算移除）
        let hitLimit933 = listed >= 20000 && queueHead935 < queue.count
        for (_, n) in queue[queueHead935...] { skipped.insert(Self.dirKey(n)) }
        return (out, mvOut, newStamps, skipped, artistMotionByDir596, artistTallDirs596, failedDirs933, hitLimit933)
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
    private static let lyricPrefixRe935 = try! NSRegularExpression(pattern: #"^\s*(cd\s*\d+\s*[-_.]?\s*)?\d{1,3}\s*[-_.、)）\]]*\s*"#)
    static func lyricKey(_ name: String) -> String {
        var s = name.lowercased().precomposedStringWithCompatibilityMapping
        // 935 预编译正则（原 range(of:.regularExpression) 每文件现编译）
        if let m = lyricPrefixRe935.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
           let r = Range(m.range, in: s), r.upperBound < s.endIndex { s.removeSubrange(r) }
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

    /// 973 录像容器扩展名：电视/相机录像格式，不当 MV 收（影视库不受影响）
    static let recordingExts973: Set<String> = ["ts", "m2ts", "mts", "tp", "trp"]

    /// 973 清一支 MV/一首歌的歌词缓存与 TTML 失败标记：同名歌词文件换了/新放了，
    /// 旧缓存不能挡住它（857 只绕 TTML，这里 LRC/TTML 一并清，播放时按同名文件重取）
    static func clearLyricCache973(_ id: String) {
        try? FileManager.default.removeItem(at: Lyrics.cacheURL(id))
        UserDefaults.standard.removeObject(forKey: "lyrics.ttmlFail857.\(id)")
        UserDefaults.standard.removeObject(forKey: "lyrics.ttmlFailFile857.\(id)")
    }

    /// 973 MV 重扫时同名歌词关联变了（新增/删除/换文件/同文件内容变了）就清歌词缓存
    static func refreshMVSidecars973(id: String, old o: MusicTrack, new t: MusicTrack) {
        let changed973: Bool
        switch (o.lyrics, t.lyrics) {
        case (nil, nil): changed973 = false
        case (nil, .some), (.some, nil): changed973 = true
        case let (.some(a), .some(b)): changed973 = a.id != b.id || fileChanged(a, b)
        }
        if changed973 { clearLyricCache973(id) }
    }

    /// 897 动态封面命名归一：小写、_/-/. 换空格、并空格
    /// （tall_animated_artwork / square-animated-artwork / square animated artwork 同一口径）
    static func motionName897(_ s: String) -> String {
        // 935 单遍归一（原三次 replacingOccurrences + split + joined，每视频/每目录都跑），结果同口径
        var out935 = ""
        out935.reserveCapacity(s.count)
        var pendingSpace935 = false
        for c in s.lowercased() {
            if c == " " || c == "_" || c == "-" || c == "." {
                if !out935.isEmpty { pendingSpace935 = true }
            } else {
                if pendingSpace935 { out935.append(" "); pendingSpace935 = false }
                out935.append(c)
            }
        }
        return out935
    }

    /// 897/973 动态封面类文件名：整名就是封面名（cover/front cover/poster/backdrop/
    /// fanart/海报/专辑封面…，可带编号后缀），或整名是 animated/motion/dynamic +
    /// artwork/cover/poster/backdrop/fanart（可带 tall/square 等前缀与编号后缀）。
    /// 973 收紧误伤：原 contains 判定会把「My Animated Cover Song」这类真 MV 歌名
    /// 也排除；现在短语必须占满整名（去前缀/编号后），歌名里带这些词的不误伤。
    static func isAnimatedArtworkName897(_ base: String) -> Bool {
        var n = motionName897(base)
        // 去掉末尾编号（cover 1 / animated artwork 2）
        if let r = n.range(of: #"\s+\d+$"#, options: .regularExpression) { n = String(n[..<r.lowerBound]) }
        let exact973: Set<String> = ["cover", "folder", "front", "front cover", "back cover",
                                     "albumart", "album art", "album cover", "cover art", "artwork",
                                     "poster", "backdrop", "fanart", "封面", "封面图", "专辑封面",
                                     "海报", "歌手海报", "动态封面", "动态海报"]
        if exact973.contains(n) { return true }
        // 去掉 tall/square 等版式前缀后，整名须是「动态词 + 封面词」
        for prefix973 in ["tall ", "square ", "wide ", "vertical ", "horizontal "] where n.hasPrefix(prefix973) {
            n = String(n.dropFirst(prefix973.count))
            break
        }
        if exact973.contains(n) { return true }
        let phrases973 = ["animated artwork", "animated cover", "animated poster", "animated backdrop", "animated fanart",
                          "motion artwork", "motion cover", "motion poster", "motion backdrop", "motion fanart",
                          "dynamic artwork", "dynamic cover", "dynamic poster", "dynamic backdrop", "dynamic fanart",
                          "动态封面", "动态海报"]
        return phrases973.contains(n)
    }

    /// 897/973 封面目录：目录名本身是 cover/poster/backdrop/fanart/海报/封面类，
    /// 里面的视频都是封面素材不当 MV（973 补 poster/backdrop/fanart/海报目录等漏网）
    static func isCoverDir897(_ dirNames: [String]) -> Bool {
        dirNames.contains { name in
            let n = motionName897(name)
            return ["cover", "covers", "artwork", "artworks", "album art", "animated artwork",
                    "poster", "posters", "backdrop", "backdrops", "fanart",
                    "封面", "封面图", "专辑封面", "海报", "歌手海报", "动态封面", "动态海报"].contains(n)
                || isAnimatedArtworkName897(name)
        }
    }
    // 973 isMVExcluded897 死代码删除（全仓无调用，扫描处直接用上面两个判定）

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
        // 935 rank 每文件只算一次取最小（原排序比较器里反复归一文件名）
        var best935: (Int, RemoteFile)?
        for f in files where isMotionCoverFile(f) {
            let r = rank(f)
            if best935 == nil || r < best935!.0 { best935 = (r, f) }
        }
        return best935?.1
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
        let dir935 = coversDir
        // 935 存在检查+写盘后台（原主线程文件 IO，扫描每目录都跑）
        let exists935 = await Task.detached(priority: .utility) { FileManager.default.fileExists(atPath: url.path) }.value
        if exists935 { return name }
        guard let d = try? await p.fetchData(f), d.count > 1000 else { return nil }
        let ok935 = await Task.detached(priority: .utility) { () -> Bool in
            try? FileManager.default.createDirectory(at: dir935, withIntermediateDirectories: true)
            return (try? d.write(to: url)) != nil
        }.value
        return ok935 ? name : nil
    }

    private func saveCover(_ p: SourceProvider, _ f: RemoteFile) async -> String? {
        // 973 封面文件名带大小+修改时间指纹：同名图换了内容（文件 id 不变）不再冻住旧图；
        // 指纹没变名字不变，存在检查照旧不重复下载。旧名文件成孤儿，下次清缓存一并清。
        let name = Hash.md5(p.source.id.uuidString + f.id + "\(f.size)|" + (f.meta["mtime"] ?? "")) + ".jpg"
        let url = coversDir.appendingPathComponent(name)
        let exists935 = await Task.detached(priority: .utility) { FileManager.default.fileExists(atPath: url.path) }.value
        if exists935 { return name }
        guard let d = try? await p.fetchData(f) else { return nil }
        // 935 ImageIO 缩略图后台解码+编码+写盘：原主线程 UIImage 整图解码+缩图+JPEG 编码+写盘，
        // 扫描每目录/每首同名图都卡主线程
        let ok935 = await Task.detached(priority: .utility) { () -> Bool in
            guard let jpg = MusicStore.shrinkArt(d) else { return false }
            // 941 写盘失败不返回文件名：原照常返回，曲目封面指向不存在的
            // 文件且签名落盘，之后永不重抓
            return (try? jpg.write(to: url)) != nil
        }.value
        return ok935 ? name : nil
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

    private var applyTagsChain935: Task<Void, Never>?
    /// artOverrides：标签里的封面替换文件夹里猜的图（手动选的封面不动）。单首（播放时）用。
    func applyTags(_ id: String, _ g: FileTags, artOverrides: Bool, persist: Bool) {
        if let o = MusicStore.store(ofTrack: id), o !== self { o.applyTags(id, g, artOverrides: artOverrides, persist: persist); return }
        // 973 MV 不在 tracks 里：按 MV 所在库路由（原先播放时读到的 MV 标签/时长/封面全丢）
        if !tracks.contains(where: { $0.id == id }), !mvs.contains(where: { $0.id == id }),
           let o = MusicStore.stores.first(where: { $0 !== self && $0.mvs.contains(where: { $0.id == id }) }) {
            o.applyTags(id, g, artOverrides: artOverrides, persist: persist); return
        }
        // 935 封面缩图放后台（原播放切歌时主线程 ImageIO 缩图）；链式排队保持多次调用顺序，
        // 无封面的调用若排在有封面之后也走链，不被旧标签覆盖
        if g.art != nil || applyTagsChain935 != nil {
            let prev935 = applyTagsChain935
            applyTagsChain935 = Task { [weak self] in
                await prev935?.value
                var g2 = g
                if let a = g.art {
                    g2.art = await Task.detached(priority: .utility) { MusicStore.shrinkArt(a) }.value
                }
                self?.applyTagsNow935(id, g2, artOverrides: artOverrides, persist: persist)
            }
            return
        }
        applyTagsNow935(id, g, artOverrides: artOverrides, persist: persist)
    }
    private func applyTagsNow935(_ id: String, _ g: FileTags, artOverrides: Bool, persist: Bool) {
        // 973 MV 标签落 mvs：歌名/歌手/年份/流派/时长/内嵌封面（专辑哨兵不动，
        // 封面按 MV id 起名不与同歌手其他 MV 共用一张）
        if let mi = mvs.firstIndex(where: { $0.id == id }) {
            var t = mvs[mi]
            if t.metaManual != true {
                if let v = g.title?.trimmed, !v.isEmpty { t.title = v }
                if let v = g.artist?.trimmed, !v.isEmpty { t.artist = v }
                if let v = g.year { t.year = v }
                if let v = g.genre?.trimmed, !v.isEmpty { t.genre = v }
            }
            if let d = g.duration, d > 0 { t.duration = d }
            if let jpg = g.art, t.coverManual != true, t.cover == nil || artOverrides {
                let name = Hash.md5("mvart:" + t.id) + ".jpg"
                let url = coversDir.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: url.path) || (try? jpg.write(to: url)) != nil {
                    t.cover = name; t.coverFolder = nil
                }
            }
            t.tagged = true
            guard t != mvs[mi] else { return }
            var all = mvs; all[mi] = t; mvs = all
            if persist { save() }
            MusicPlayer.shared.refreshInfo([t])
            return
        }
        guard let i = tracks.firstIndex(where: { $0.id == id }) else { return }
        var t = tracks[i]
        let oldKey = t.albumKey
        var knownCovers935 = Set<String>()
        Self.merge(&t, g, artOverrides: artOverrides, covers: coversDir, knownCovers935: &knownCovers935)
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
    /// 935 knownCovers：本批已确认落盘的封面名，同专辑后续曲目不再逐首 stat/写同一文件
    private static func merge(_ t: inout MusicTrack, _ g: FileTags, artOverrides: Bool, covers coverDir: URL,
                              knownCovers935: inout Set<String>) {
        if let v = g.rgTrack { t.rgTrack = v }
        if let v = g.rgAlbum { t.rgAlbum = v }
        if let v = g.rgTrackPeak { t.rgTrackPeak = v }
        if let v = g.rgAlbumPeak { t.rgAlbumPeak = v }
        if t.isCue {
            // 分轨的歌名 / 曲序来自 CUE；整轨文件的标签只取封面
            if let jpg = g.art, t.coverManual != true, t.cover == nil || t.coverFolder == true {
                let name = Hash.md5("art:" + t.albumKey) + ".jpg"
                if knownCovers935.contains(name) { t.cover = name; t.coverFolder = nil }
                else {
                    let url = coverDir.appendingPathComponent(name)
                    if FileManager.default.fileExists(atPath: url.path) || (try? jpg.write(to: url)) != nil {
                        t.cover = name; t.coverFolder = nil; knownCovers935.insert(name)
                    }
                }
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
            if knownCovers935.contains(name) { t.cover = name; t.coverFolder = nil }
            else {
                let url = coverDir.appendingPathComponent(name)
                if FileManager.default.fileExists(atPath: url.path) || (try? jpg.write(to: url)) != nil {
                    t.cover = name; t.coverFolder = nil; knownCovers935.insert(name)
                }
            }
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
        var artNameCache935: [String: String] = [:]   // 935 albumKey→标签封面名缓存，原逐首 md5
        for (_, ids) in groups where ids.count > 1 {
            // 同一张图被不同专辑共用 = 文件夹猜的（标签封面按专辑起名，不会跨专辑共用）
            guard Set(ids.map { all[$0].albumKey }).count >= 2 else { continue }
            for j in ids where all[j].coverFolder == true || folder == nil {
                let key935 = all[j].albumKey
                let artName935 = artNameCache935[key935] ?? {
                    let v = Hash.md5("art:" + key935) + ".jpg"; artNameCache935[key935] = v; return v
                }()
                if all[j].cover == artName935 { continue }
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
    /// 935 中间批只合并标签一次发布；专辑归并/散装封面清理/同专辑补封面推迟到 final 一次做完
    /// （原每批 400 首整表发布三次 + 全库归并一遍，5000 首读标签连发十余轮）
    private func commitTags(_ batch: [(String, FileTags)], folder: UUID, final935: Bool = true) {
        if !batch.isEmpty {
            var all = tracks
            var pos: [String: Int] = [:]
            for (i, t) in all.enumerated() where t.folderId == folder { pos[t.id] = i }
            let spoken = (folders.first { $0.id == folder }?.k ?? .music).spoken
            // 1.23.33：同文件夹里多数文件判定的老编码（GBK / Big5），其余老标签也按它重试
            var encCount = folderEnc[folder] ?? [:]
            for (_, g) in batch { if let e = g.legacyEnc { encCount[e, default: 0] += 1 } }
            folderEnc[folder] = encCount
            let major = encCount.max { $0.value < $1.value }?.key
            var knownCovers935 = Set<String>()
            for (id, g0) in batch {
                guard let i = pos[id] else { continue }
                var g = g0
                if let major { MusicTagReader.redecode(&g, as: major) }
                let keep = (all[i].album, all[i].albumArtist, all[i].disc)
                Self.merge(&all[i], g, artOverrides: false, covers: coversDir, knownCovers935: &knownCovers935)
                // 有声书 / 播客：标签里的专辑名不拆书，仍按文件夹归成一本
                if spoken { all[i].album = keep.0; all[i].albumArtist = keep.1; all[i].disc = keep.2 }
            }   // 文件夹里的封面图优先
            tracks = all
        }
        guard final935 else { return }
        applyGrouping()
        var all = tracks
        let dropped935 = Self.dropMixedFolderCovers(&all, folder: folder)
        // 同专辑没读到封面的歌用读到的封面
        var covers: [String: String] = [:]
        for t in all where t.folderId == folder { if let c = t.cover, covers[t.albumKey] == nil { covers[t.albumKey] = c } }
        var filled935 = 0
        for i in all.indices where all[i].folderId == folder && all[i].cover == nil {
            if let c = covers[all[i].albumKey] { all[i].cover = c; filled935 += 1 }
        }
        if dropped935 > 0 || filled935 > 0 { tracks = all }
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
        defer { scanning = nil; drainPendingScans881() }
        let n = await tagPass(folder, provider: p, force: true)
        guard !stopped(folder.id) else { return }
        // 973 文件夹手动重读含 MV（mp4 类重读标签、没时长的重探；已有时长的 mkv 不重复探）
        var allMV973 = mvs
        var mvReset973 = false
        for i in allMV973.indices where allMV973[i].folderId == folder.id
            && (["mp4", "m4v", "mov"].contains(allMV973[i].file.ext) || allMV973[i].duration == nil) {
            allMV973[i].tagged = false; mvReset973 = true
        }
        if mvReset973 { mvs = allMV973; await mvTagPass(folder, provider: p) }
        guard !stopped(folder.id) else { return }
        lastResult = (n > 0 ? "「\(folder.title)」读到 \(n) 首的标签" : "「\(folder.title)」没读到标签")
            + (tagFailureNote949.map { "；" + $0 } ?? "")
    }

    /// 951 主页菜单「读取标签」：全部音乐文件夹依次读（与文件源同功能，断点续读）
    func readAllTags951() async {
        if tagJob949 != nil { await resumeTagJob949(manual949: true); return }
        guard scanning == nil else { lastResult = "正在扫描或读取标签，稍后再试"; return }
        var skipped951 = false
        for f in folders where f.k == .music {
            guard let s = SourceStore.shared.source(f.sourceId) else { continue }
            if s.kind == .pan115 { skipped951 = true; continue }
            if SourceStore.shared.provider(for: s) is EmbyProvider { continue }
            await readTags(f)
        }
        if skipped951 { lastResult = (lastResult ?? "标签读取完成") + "（115 不批量读）" }
    }

    /// 985 有声书首页「读取标签」/ 下拉：同音乐 949–951 口径。
    /// 有未完成/失败任务先断点续读或重试失败名单（不被其他文件夹覆盖任务），
    /// 再依次读其余文件夹未读标签的文件（115、Emby 跳过）；失败集末尾
    /// 自动重试、仍失败点名（tagPass949 + tagFailureNote949），不静默绕开。
    /// 扫描中点按排队，当前扫描收尾自动接着读（drainPendingScans881）。
    func continueTags(_ kind: MusicKind) async {
        let st = MusicStore.store(forKind: kind)
        if st !== self { await st.continueTags(kind); return }
        guard scanning == nil else {
            pendingResume949 = true
            lastResult = "正在扫描或读取标签，已排队，扫完自动继续读取标签"
            return
        }
        if tagJob949 != nil { await resumeTagJob949(manual949: true); return }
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
            if tagJob949 != nil { break }   // 985 本夹有失败名单保留，先停在此夹供重试，不覆盖任务
        }
        lastResult = (total > 0 ? "读到 \(total) 个文件的标签" : "没有需要读取标签的文件")
            + (tagFailureNote949.map { "；" + $0 } ?? "")
            + (skipped115 ? "（115 不批量读）" : "")
        drainPendingScans881()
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
            // 973 选中的 MV 一并重读（原 tagPass 只读 tracks，MV 点重新读取标签是假钮）：
            // 摘掉 tagged 让 mvTagPass 重读歌名/歌手/时长
            let mvIds973 = Set(mvs.filter { $0.folderId == fid && ids.contains($0.id) }.map(\.id))
            if !mvIds973.isEmpty {
                var all = mvs
                for i in all.indices where mvIds973.contains(all[i].id) { all[i].tagged = false }
                mvs = all
                await mvTagPass(f, provider: p)
                total += mvIds973.count
            }
            scanning = nil
        }
        lastResult = total > 0 ? "\(title)读到 \(total) 个文件的标签" : "\(title)没读到标签"
    }

    /// 同时读 2 首（低优先级）；返回读到标签的首数
    /// MV 的标签：只读 MP4 / M4V / MOV 里的歌名和歌手（MKV 等按文件名），一个一个读，不取封面
    private func mvTagPass(_ folder: MusicFolder, provider p: SourceProvider) async {
        // 973 mkv/avi/flv 等读不了标签的 MV 也进这一趟：只探时长（VLC 解析），
        // 不然永远没时长牌。探过（tagged 置位）不再重复探，文件变了/改名后重探。
        let need = mvs.filter { $0.folderId == folder.id && !$0.tagged
            && (["mp4", "m4v", "mov"].contains($0.file.ext) || $0.duration == nil) }
        guard !need.isEmpty else { return }
        // 935 批量发布：原逐支 MV 下标赋值触发 @Published 整页刷新 + firstIndex 线性扫 O(M²)；
        // 现 id 索引一次、攒 100 支一次整表发布，停止时先刷已读结果（口径同原逐支写回）
        var pos935: [String: Int] = [:]
        for (i, t) in mvs.enumerated() where pos935[t.id] == nil { pos935[t.id] = i }
        var pending935: [(String, FileTags?)] = []
        func flush935() {
            guard !pending935.isEmpty else { return }
            var all = mvs
            for (id, g) in pending935 {
                let i: Int?
                if let j = pos935[id], j < all.count, all[j].id == id { i = j }
                else { i = all.firstIndex(where: { $0.id == id }) }
                guard let i else { continue }
                all[i].tagged = true
                // 973 手动改过的歌名/歌手/年份不被标签覆盖（原 mvTagPass 不查 metaManual）
                if all[i].metaManual != true {
                    if let v = g?.title?.trimmed, !v.isEmpty { all[i].title = v }
                    if let v = g?.artist?.trimmed, !v.isEmpty { all[i].artist = v }
                    if let v = g?.year { all[i].year = v }
                }
                if let v = g?.duration, v > 0 { all[i].duration = v }
            }
            pending935 = []
            mvs = all
            save()   // 949 MV 标签每批落盘，被杀不丢已读
        }
        var done = 0
        // 973 三支并发读标签/探时长：原逐支串行，mkv 探时长一支最长 14 秒，
        // 一夹几十支扫描能卡十几分钟像假死
        var idx973 = 0
        while idx973 < need.count {
            if stopped(folder.id) { flush935(); return }
            let chunk973 = Array(need[idx973..<min(idx973 + 3, need.count)])
            idx973 += chunk973.count
            await withTaskGroup(of: (String, FileTags?).self) { group in
                for t in chunk973 {
                    group.addTask(priority: .utility) {
                        var g: FileTags? = nil
                        if ["mp4", "m4v", "mov"].contains(t.file.ext) {
                            g = await MusicTagReader.readSmallArt(p, t.file, wantArt: false)
                        }
                        // 973 标签没给时长（mkv 等整类）用 VLC 探一遍，只取时长不取标题歌手
                        if g?.duration == nil, t.duration == nil, let playable973 = try? await p.playable(t.file),
                           let dur973 = await MVProbe973.duration(playable973) {
                            var gg = g ?? FileTags()
                            gg.duration = dur973
                            g = gg
                        }
                        return (t.id, g)
                    }
                }
                for await r in group {
                    pending935.append(r)
                    done += 1
                    if done % 5 == 0 { scanning = "\(folder.title)（读取 MV 标签 \(done)/\(need.count)）" }
                }
            }
            if pending935.count >= 100 { flush935() }
        }
        flush935()
        save()
    }

    private func tagPass(_ folder: MusicFolder, provider p: SourceProvider, force: Bool, only: Set<String>? = nil, retry949: Bool = false, jobOnly986: Set<String>? = nil) async -> Int {
        // 949 整文件夹读标签建/续任务：已读 id 跳过（断点），失败名单单独记
        let jobActive949 = only == nil
        var priorDone949 = Set<String>()
        var total949 = 0
        var resumed949 = false
        if jobActive949 {
            tagFailureNote949 = nil
            if let j = tagJob949, j.folderId == folder.id, !j.finished {
                priorDone949 = Set(j.done); total949 = j.total; resumed949 = !priorDone949.isEmpty
            }
        }
        let need = tracks.filter { $0.folderId == folder.id && (force || !$0.tagged || jobOnly986?.contains($0.id) == true) && (only?.contains($0.id) ?? true) && (jobOnly986?.contains($0.id) ?? true) && !priorDone949.contains($0.id) }
        // CUE 分轨共用一个整轨文件：每个文件只读一次，结果给同文件的所有分轨
        var sibs: [String: [String]] = [:]
        var todo: [MusicTrack] = []
        for t in need {
            if sibs[t.file.id] == nil { todo.append(t) }
            sibs[t.file.id, default: []].append(t.id)
        }
        let idsByFirst = Dictionary(todo.map { ($0.id, sibs[$0.file.id] ?? [$0.id]) }, uniquingKeysWith: { a, _ in a })
        if jobActive949 {
            if total949 == 0 { total949 = todo.count }
            if tagJob949?.folderId != folder.id || tagJob949?.finished == true {
                tagJob949 = TagJob949(folderId: folder.id, force: force, total: total949, done: [], failed: [:], finished: false)
            }
            persistTagJob949()
        }
        guard !todo.isEmpty else {
            // 986 名单里的歌已不在库/已读完：清任务，不留计数无限点
            if jobActive949 { tagJob949 = nil; persistTagJob949() }
            return 0
        }
        scanning = "\(folder.title)（\(retry949 || jobOnly986 != nil ? "重试失败标签" : "读取标签") 0/\(todo.count)）"
        var done = 0, got = 0
        var failed949: [String: String] = [:]
        var reasons986: [String: String] = [:]
        var terminal986: [String: Int] = [:]
        var doneSet949 = priorDone949
        var pending: [(String, FileTags)] = []
        var committedAny935 = false
        var lastCommit = Date()
        let fid = folder.id
        await withTaskGroup(of: (String, TagOutcome986).self) { g in
            var it = todo.makeIterator()
            // 低优先级、同时 2 首；文件夹里已有封面图的歌不取内嵌封面
            for _ in 0..<2 {
                if let t = it.next() { let f = t.file; let id = t.id; let art = t.cover == nil || t.coverFolder == true; g.addTask(priority: .utility) { (id, await MusicTagReader.readOutcome986(p, f, wantArt: art)) } }
            }
            while let (id, outcome986) = await g.next() {
                if stopped(fid) { g.cancelAll(); break }
                done += 1
                doneSet949.insert(id)
                switch outcome986 {
                case .tags(let tags):
                    for sid in idsByFirst[id] ?? [id] { pending.append((sid, tags)) }
                    got += 1
                    failed949[id] = nil; reasons986[id] = nil
                case .terminal986(let why986):
                    // 986 没内嵌标签/不支持/文件没了：标已读按文件名显示，清出失败名单不再重试
                    for sid in idsByFirst[id] ?? [id] { pending.append((sid, FileTags())) }
                    terminal986[why986, default: 0] += 1
                    failed949[id] = nil; reasons986[id] = nil
                case .failed986(let why986):
                    let name949 = todo.first(where: { $0.id == id })?.file.name ?? id
                    failed949[id] = name949; reasons986[id] = why986
                }
                if done % 5 == 0 || done == todo.count {
                    let label949 = retry949 || jobOnly986 != nil ? "重试失败标签" : (resumed949 ? "继续读取标签" : "读取标签")
                    let shown949 = jobActive949 ? priorDone949.count + done : done
                    let totalShown949 = jobActive949 ? max(total949, shown949) : todo.count
                    scanning = "\(folder.title)（\(label949) \(shown949)/\(totalShown949)）"
                }
                // 每 400 首或 15 秒写回一次；949 每批落盘+任务进度落盘，被杀最多丢一批
                if (pending.count >= 400 || (!pending.isEmpty && Date().timeIntervalSince(lastCommit) > 15)) && !MenuGate.isOpen {
                    commitTags(pending, folder: fid, final935: false); pending = []; committedAny935 = true; lastCommit = Date()
                    save()
                    if jobActive949, var j = tagJob949 {
                        j.done = Array(doneSet949); j.failed = failed949; j.reasons986 = reasons986; tagJob949 = j; persistTagJob949()
                    }
                } else if jobActive949, done % 100 == 0, var j = tagJob949 {
                    j.done = Array(doneSet949); j.failed = failed949; j.reasons986 = reasons986; tagJob949 = j; persistTagJob949()
                }
                if let t = it.next() { let f = t.file; let nid = t.id; let art = t.cover == nil || t.coverFolder == true; g.addTask(priority: .utility) { (nid, await MusicTagReader.readOutcome986(p, f, wantArt: art)) } }
            }
        }
        if stopped(fid) {
            if jobActive949, var j = tagJob949 {
                j.done = Array(doneSet949); j.failed = failed949; j.reasons986 = reasons986; tagJob949 = j; persistTagJob949()
            }
            lastResult = "「\(folder.title)」已移除，读取标签已停止"; return got
        }
        if !pending.isEmpty || committedAny935 { commitTags(pending, folder: fid, final935: true) }
        folderEnc[fid] = nil
        save()
        if jobActive949 {
            // 949 整批读完自动重试失败的；还失败保留名单明说，菜单可再重试
            var still949 = failed949
            var stillReasons986 = reasons986
            // 986 手动重试（jobOnly）不再整批自动重跑一遍装忙；首次整批仍自动重试一次
            if !failed949.isEmpty, !retry949, jobOnly986 == nil {
                let retryGot949 = await tagPass(folder, provider: p, force: true, only: Set(failed949.keys), retry949: true)
                got += retryGot949
                still949 = lastTagFailures949; stillReasons986 = lastTagReasons986
            }
            let terminalNote986 = terminal986.isEmpty ? nil
                : terminal986.sorted { $0.value > $1.value }.map { "\($0.key) \($0.value) 首，已按文件名显示不再重试" }.joined(separator: "；")
            if still949.isEmpty {
                tagJob949 = nil; persistTagJob949(); tagFailureNote949 = terminalNote986
            } else {
                var j = tagJob949 ?? TagJob949(folderId: fid, force: force, total: total949, done: [], failed: [:], finished: false)
                j.done = Array(doneSet949); j.failed = still949; j.reasons986 = stillReasons986; j.finished = true
                tagJob949 = j; persistTagJob949()
                // 986 按原因分组点名，不再只报总数
                let groups986 = Dictionary(grouping: still949.keys, by: { stillReasons986[$0] ?? "读不到" })
                    .sorted { $0.value.count > $1.value.count }
                    .map { g -> String in
                        let names = g.value.compactMap { still949[$0] }.sorted().prefix(3).joined(separator: "、")
                        return "\(g.key) \(g.value.count) 首（\(names)\(g.value.count > 3 ? " 等" : "")）"
                    }.joined(separator: "；")
                tagFailureNote949 = "\(still949.count) 首仍读不到：\(groups986)"
                    + (terminalNote986.map { "；" + $0 } ?? "")
            }
        } else if retry949 {
            lastTagFailures949 = failed949; lastTagReasons986 = reasons986
        }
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
        // 935 ImageIO 缩略图代替整图解码（同步 API 保留，手动选封面单次）
        guard let jpg = Self.shrinkArt(d) else { return false }
        let name = Hash.md5("web:" + key + String(Date().timeIntervalSince1970)) + ".jpg"
        do { try jpg.write(to: coversDir.appendingPathComponent(name)) } catch { return false }
        // 935 一次整表发布（原逐首下标赋值，每首触发 tracks didSet 全套失效）
        var all = tracks
        var changed = false
        for j in all.indices where all[j].albumKey == key && (manual || all[j].cover == nil) {
            all[j].cover = name; changed = true
            if manual { all[j].coverManual = true }
        }
        if changed { tracks = all; save() }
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
        // 935 快路径：无括号不跑 junk 正则、开头非数字/括号不跑 yearRe（结果不变）
        if t.contains(where: { "[(【（".contains($0) }) {
            t = junk.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: "")
        }
        if let first935 = t.first(where: { !$0.isWhitespace }), first935.isNumber || first935 == "[" || first935 == "(" {
            t = yearRe.stringByReplacingMatches(in: t, range: NSRange(t.startIndex..., in: t), withTemplate: "")
        }
        t = t.replacingOccurrences(of: "_", with: " ").trimmed
        return t.isEmpty ? s : t
    }

    /// 歌所在子文件夹（相对音乐库文件夹）；最后一层是 CD1 / Disc 2 / 碟1 时算到上一层，同一张专辑的各碟归在一起
    static func dirKey(_ names: [String]) -> String {
        var d = names
        // 935 快路径：末层不以 cd/disc/disk/碟 开头不跑正则
        if let last = d.last?.trimmed.lowercased(),
           last.hasPrefix("cd") || last.hasPrefix("disc") || last.hasPrefix("disk") || last.hasPrefix("碟"),
           groups(discRe, last) != nil { d.removeLast() }
        return "/" + d.joined(separator: "/")
    }

    private static func groups(_ re: NSRegularExpression, _ s: String) -> [String]? {
        guard let m = re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) else { return nil }
        return (1..<m.numberOfRanges).map { i in Range(m.range(at: i), in: s).map { String(s[$0]) } ?? "" }
    }

    /// 935 书籍目录上下文（同目录只算一次，原 bookify 每集重跑 parse 整套正则）
    struct BookCtx935 { var album: String; var albumArtist: String; var year: Int?; var disc: Int? }
    static func bookContext935(names: [String], rootName: String, rootDir: String?) -> BookCtx935 {
        // 音乐库直接加的是这本书的文件夹（下面就是 Season 1 / 第一季 / 1 …）：书名用库文件夹名
        if names.isEmpty || isVolumeDir(names[0]) {
            return BookCtx935(album: clean(rootName), albumArtist: "未知歌手", year: nil,
                              disc: names.first.flatMap { volumeNumber($0) })
        }
        // 作者只从文件夹名推断：文件名「歌名 - 歌手」会把每首拆成一本（1.23.27）
        let ctx = dirParse935(names: Array(names.prefix(1)), rootName: rootName, rootDir: rootDir)
        return BookCtx935(album: ctx.album, albumArtist: ctx.artist ?? "未知歌手", year: ctx.year,
                          disc: names.count > 1 ? volumeNumber(names[1]) : nil)
    }
    static func applyBook935(_ t: inout MusicTrack, ctx: BookCtx935) {
        t.album = ctx.album
        t.albumArtist = ctx.albumArtist
        if let y = ctx.year { t.year = y }
        t.disc = ctx.disc
    }
    /// 有声书 / 播客：音乐库文件夹下的第一层子文件夹是一本书，再往下的「第一季 / 第二季 / 1 / 2」只是分卷，不拆成几本
    static func bookify(_ t: inout MusicTrack, names: [String], rootName: String, rootDir: String?) {
        applyBook935(&t, ctx: bookContext935(names: names, rootName: rootName, rootDir: rootDir))
    }

    /// 「Season 1」「S02」「第一季」「第2部」「卷三」「上部」「1」「CD2」这类分卷文件夹
    private static let volumeRe935: [NSRegularExpression] = [
        try! NSRegularExpression(pattern: #"^\d{1,3}$"#),
        try! NSRegularExpression(pattern: #"^(season|s|vol|volume|part|cd|disc|disk)[\s._-]*\d{1,3}$"#),
        try! NSRegularExpression(pattern: #"^第?[\d一二两三四五六七八九十]{1,3}\s*[季部卷册篇辑期]"#),
    ]
    static func isVolumeDir(_ name: String) -> Bool {
        let s = name.trimmed.lowercased()
        // 935 预编译正则（原三条 range(of:.regularExpression) 每目录现编译）
        let ns935 = NSRange(s.startIndex..., in: s)
        if volumeRe935.contains(where: { $0.firstMatch(in: s, range: ns935) != nil }) { return true }
        return ["上", "中", "下", "上部", "中部", "下部", "上册", "下册", "上卷", "下卷"].contains(s)
    }

    /// 「第二季」「S02」「2」「卷三」→ 2 / 2 / 2 / 3；认不出返回 nil
    private static let volumeNumRe935 = try! NSRegularExpression(pattern: #"\d{1,3}"#)
    static func volumeNumber(_ name: String) -> Int? {
        let s = name.trimmed
        if let m = volumeNumRe935.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)),
           let r = Range(m.range, in: s), let n = Int(s[r]) { return n }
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

    /// 935 目录级解析上下文：同目录文件的专辑/歌手/年份/碟号只算一次
    /// （原 parse 每文件重跑 clean/indexRe/dateTail 等整套正则，扫描主线程大头）
    struct DirParse935 { var artist: String?; var album: String; var year: Int?; var disc: Int?; var dirsEmpty: Bool }
    static func dirParse935(names: [String], rootName: String, rootDir: String?) -> DirParse935 {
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
        return DirParse935(artist: artist, album: album, year: year, disc: disc, dirsEmpty: dirs.isEmpty)
    }
    static func parse935(_ f: RemoteFile, ctx: DirParse935) -> MusicTrack {
        var artist = ctx.artist
        var title = f.baseName.trimmed
        var track: Int?
        // 935 快路径：标题不以数字开头不跑 trackRe
        if title.first?.isNumber == true, let g = groups(trackRe, title) { track = Int(g[0]); title = g[1].trimmed }
        if let r = title.range(of: " - ") {
            let left = String(title[..<r.lowerBound]).trimmed, right = String(title[r.upperBound...]).trimmed
            if !right.isEmpty {
                if artist == nil || ctx.dirsEmpty { artist = left }
                title = right
            }
        }
        var t = MusicTrack(id: f.id, sourceId: UUID(), folderId: UUID(), file: f, title: title, artist: artist ?? "未知歌手", album: ctx.album,
                           track: track, disc: ctx.disc)
        t.year = ctx.year
        return t
    }
    static func parse(_ f: RemoteFile, names: [String], rootName: String, rootDir: String? = nil) -> MusicTrack {
        parse935(f, ctx: dirParse935(names: names, rootName: rootName, rootDir: rootDir))
    }

    static func track(emby f: RemoteFile, source s: MediaSource, folder: MusicFolder) -> MusicTrack {
        MusicTrack(id: s.id.uuidString + ":" + f.id, sourceId: s.id, folderId: folder.id, file: f, title: f.name,
                   artist: f.meta["artist"].flatMap { $0.isEmpty ? nil : $0 } ?? "未知歌手",
                   album: f.meta["album"].flatMap { $0.isEmpty ? nil : $0 } ?? "未知专辑",
                   track: f.meta["episode"].flatMap(Int.init), disc: f.meta["season"].flatMap(Int.init),
                   duration: f.meta["runtime"].flatMap(Double.init), cover: f.posterURL?.absoluteString, tagged: true)
    }
}
