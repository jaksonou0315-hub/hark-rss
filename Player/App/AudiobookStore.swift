import Foundation

// MARK: - 1.23.188：音频分通道
// 音乐（含环境音）、有声书、播客、电台各管各的数据，改一个不影响另一个；播放器（MusicPlayer）还是同一个，各通道只把曲目交给它。
//   音乐   Application Support/Music       （folders.json、Tracks/、mvs.json、Covers/、Offline/、Lyrics/、music-user.json）
//   有声书 Application Support/Audiobooks  （folders.json、Tracks/、Covers/、Offline/、books.json、resume.json、transcripts/）
//   播客   Application Support/Podcasts    （podcasts.json、resume.json）
//   电台   Application Support/Radio       （radio.json）
// 有声书库和音乐库是同一个类（MusicStore）的两个实例：扫描、读标签代码相同，但数据、封面、缓存、扫描状态各自独立；
// 音乐的专辑归并、歌手别名、地区、刮削只跑音乐库。旧版本合在一起的数据第一次启动时拆开一次（ChannelSplit）。

enum ChannelDirs {
    static func dir(_ name: String) -> URL {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent(name, isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    static let music = dir("Music")
    static let podcasts = dir("Podcasts")
    static let radio = dir("Radio")
    /// 新位置还没有时，把旧文件 / 文件夹复制过去（旧的留着不删）
    static func adopt(_ old: URL, _ new: URL) {
        let fm = FileManager.default
        guard !fm.fileExists(atPath: new.path), fm.fileExists(atPath: old.path) else { return }
        try? fm.createDirectory(at: new.deletingLastPathComponent(), withIntermediateDirectories: true)
        try? fm.copyItem(at: old, to: new)
    }
}

enum AudiobookStore {
    @MainActor static var shared: MusicStore { MusicStore.books }
    static let dir = ChannelDirs.dir("Audiobooks")
    static let coverDir: URL = {
        let d = dir.appendingPathComponent("Covers", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    static let offlineDir: URL = {
        let d = dir.appendingPathComponent("Offline", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        var v = d
        var rv = URLResourceValues(); rv.isExcludedFromBackup = true
        try? v.setResourceValues(rv)
        return d
    }()
}

// MARK: - 两个库之间的查找（界面和播放器不用关心一本书 / 一首歌在哪个库）

extension MusicStore {
    static var stores: [MusicStore] { [shared, books] }
    static var allFolders: [MusicFolder] { shared.folders + books.folders }
    static var allTracks: [MusicTrack] { shared.tracks + books.tracks }
    /// 有声书文件夹进有声书库，其他类型（音乐、环境音、旧的网盘播客）进音乐库
    static func store(forKind k: MusicKind) -> MusicStore { k == .audiobook ? books : shared }
    static func store(folderId: UUID) -> MusicStore? {
        if books.folders.contains(where: { $0.id == folderId }) { return books }
        if shared.folders.contains(where: { $0.id == folderId }) { return shared }
        return nil
    }
    static func store(for f: MusicFolder) -> MusicStore { store(folderId: f.id) ?? store(forKind: f.k) }
    static func folder(_ sourceId: UUID, _ dir: RemoteFile?) -> MusicFolder? {
        allFolders.first { $0.sourceId == sourceId && $0.dir?.id == dir?.id }
    }
    /// 这首在哪个库（同一个文件在两个库的文件夹里都有时，归文件夹套文件夹规则判定的那个）
    static func store(ofTrack id: String) -> MusicStore? {
        let inBooks = books.tracks.contains { $0.id == id }, inMusic = shared.tracks.contains { $0.id == id }
        if inBooks && inMusic, let fid = shared.owningFolder(of: id), let s = store(folderId: fid) { return s }
        return inBooks ? books : inMusic ? shared : nil
    }
    static func store(ofAlbum key: String) -> MusicStore? {
        if books.tracks.contains(where: { $0.albumKey == key }) { return books }
        if shared.tracks.contains(where: { $0.albumKey == key }) { return shared }
        return nil
    }
    static func track(_ id: String) -> MusicTrack? {
        store(ofTrack: id)?.tracks.first { $0.id == id }
    }
    /// 封面文件名 → 本机路径（先找有声书库的封面目录，再找音乐库的）
    nonisolated static func coverURL(_ name: String) -> URL {
        let b = AudiobookStore.coverDir.appendingPathComponent(name)
        if FileManager.default.fileExists(atPath: b.path) { return b }
        return ChannelDirs.music.appendingPathComponent("Covers", isDirectory: true).appendingPathComponent(name)
    }
}

// MARK: - 一次性迁移：旧版本的音乐库（音乐 + 有声书 + 环境音在一起）拆成音乐库和有声书库

enum ChannelSplit {
    static let flagKey = "channels.split.v1"
    static let historyKey = "channels.history.v1"
    private static let lock = NSLock()
    private struct Saved: Codable { var folders: [MusicFolder]; var tracks: [MusicTrack] }

    /// 两个库读盘前都会调用；只做一次。旧文件先整份备份到 Music/PreSplit，之后每次重试都从备份读，所以中途失败重来也不会丢。
    static func runIfNeeded() {
        lock.lock(); defer { lock.unlock() }
        let ud = UserDefaults.standard
        guard !ud.bool(forKey: flagKey) else { return }
        let fm = FileManager.default
        let music = ChannelDirs.music, books = AudiobookStore.dir
        let backup = music.appendingPathComponent("PreSplit", isDirectory: true)
        let oldFolders = music.appendingPathComponent("folders.json"), oldTracks = music.appendingPathComponent("Tracks", isDirectory: true)
        let legacy = music.appendingPathComponent("music.json")
        // 1) 备份（只在第一次）
        if !fm.fileExists(atPath: backup.path) {
            let hasData = fm.fileExists(atPath: oldFolders.path) || fm.fileExists(atPath: legacy.path)
            guard hasData else { ud.set(true, forKey: flagKey); return }      // 新装 / 空库：没东西要拆
            let tmp = music.appendingPathComponent("PreSplit.tmp", isDirectory: true)
            try? fm.removeItem(at: tmp)
            do {
                try fm.createDirectory(at: tmp, withIntermediateDirectories: true)
                if fm.fileExists(atPath: oldFolders.path) { try fm.copyItem(at: oldFolders, to: tmp.appendingPathComponent("folders.json")) }
                if fm.fileExists(atPath: oldTracks.path) { try fm.copyItem(at: oldTracks, to: tmp.appendingPathComponent("Tracks")) }
                if fm.fileExists(atPath: legacy.path) { try fm.copyItem(at: legacy, to: tmp.appendingPathComponent("music.json")) }
                try fm.moveItem(at: tmp, to: backup)
            } catch { return }      // 备份不成功就不动旧数据，下次启动再试
        }
        // 2) 从备份读出全部文件夹和曲目
        let dec = JSONDecoder()
        var folders: [MusicFolder] = [], tracks: [MusicTrack] = []
        if let d = try? Data(contentsOf: backup.appendingPathComponent("music.json")), let s = try? dec.decode(Saved.self, from: d) {
            folders = s.folders; tracks = s.tracks
        } else {
            if let d = try? Data(contentsOf: backup.appendingPathComponent("folders.json")) {
                guard let f = try? dec.decode([MusicFolder].self, from: d) else { return }
                folders = f
            }
            let td = backup.appendingPathComponent("Tracks", isDirectory: true)
            for n in ((try? fm.contentsOfDirectory(atPath: td.path)) ?? []) where n.hasSuffix(".json") {
                guard let d = try? Data(contentsOf: td.appendingPathComponent(n)), let t = try? dec.decode([MusicTrack].self, from: d) else { return }
                tracks += t
            }
        }
        let bookIds = Set(folders.filter { $0.k == .audiobook }.map(\.id))
        guard !bookIds.isEmpty else {      // 没有有声书文件夹：音乐库原样不动，备份也不用留
            try? fm.removeItem(at: backup)
            ud.set(true, forKey: flagKey); return
        }
        let bookFolders = folders.filter { bookIds.contains($0.id) }, musicFolders = folders.filter { !bookIds.contains($0.id) }
        let bookTracks = tracks.filter { bookIds.contains($0.folderId) }, musicTracks = tracks.filter { !bookIds.contains($0.folderId) }
        // 3) 写有声书库，读回来核对
        let enc = JSONEncoder()
        let bt = books.appendingPathComponent("Tracks", isDirectory: true)
        try? fm.removeItem(at: bt)
        try? fm.createDirectory(at: bt, withIntermediateDirectories: true)
        guard let fd = try? enc.encode(bookFolders), (try? fd.write(to: books.appendingPathComponent("folders.json"), options: .atomic)) != nil else { return }
        for (sid, ts) in Dictionary(grouping: bookTracks, by: \.sourceId) {
            guard let d = try? enc.encode(ts), (try? d.write(to: bt.appendingPathComponent(sid.uuidString + ".json"), options: .atomic)) != nil else { return }
        }
        var back = 0
        for n in ((try? fm.contentsOfDirectory(atPath: bt.path)) ?? []) where n.hasSuffix(".json") {
            back += (try? Data(contentsOf: bt.appendingPathComponent(n))).flatMap { try? dec.decode([MusicTrack].self, from: $0) }?.count ?? 0
        }
        guard back == bookTracks.count else { return }
        // 4) 有声书的封面复制一份到有声书库；已缓存到本机的章节挪到有声书的缓存目录
        let oldCovers = music.appendingPathComponent("Covers", isDirectory: true)
        for c in Set(bookTracks.flatMap { [$0.cover, $0.motionCover] }.compactMap { $0 }) where !c.hasPrefix("http") {
            let src = oldCovers.appendingPathComponent(c), dst = AudiobookStore.coverDir.appendingPathComponent(c)
            if fm.fileExists(atPath: src.path), !fm.fileExists(atPath: dst.path) { try? fm.copyItem(at: src, to: dst) }
        }
        let oldOffline = music.appendingPathComponent("Offline", isDirectory: true)
        let keys = Set(bookTracks.map { Hash.md5($0.offlineId) })
        for n in ((try? fm.contentsOfDirectory(atPath: oldOffline.path)) ?? []) where keys.contains((n as NSString).deletingPathExtension) {
            let dst = AudiobookStore.offlineDir.appendingPathComponent(n)
            if !fm.fileExists(atPath: dst.path) { try? fm.moveItem(at: oldOffline.appendingPathComponent(n), to: dst) }
        }
        // 5) 音乐库只留音乐 / 环境音
        guard let md = try? enc.encode(musicFolders), (try? md.write(to: oldFolders, options: .atomic)) != nil else { return }
        try? fm.createDirectory(at: oldTracks, withIntermediateDirectories: true)
        let groups = Dictionary(grouping: musicTracks, by: \.sourceId)
        for (sid, ts) in groups {
            guard let d = try? enc.encode(ts), (try? d.write(to: oldTracks.appendingPathComponent(sid.uuidString + ".json"), options: .atomic)) != nil else { return }
        }
        for n in ((try? fm.contentsOfDirectory(atPath: oldTracks.path)) ?? []) where n.hasSuffix(".json") {
            if let id = UUID(uuidString: String(n.dropLast(5))), groups[id] == nil { try? fm.removeItem(at: oldTracks.appendingPathComponent(n)) }
        }
        try? fm.removeItem(at: legacy)
        ud.set(true, forKey: flagKey)
        // 备份 Music/PreSplit 先留着（以后的版本再清）
    }

    /// 有声书 / 播客 / 电台以前也记进音乐的「最近播放」和播放次数：拆开后只留音乐的（一次）
    @MainActor static func cleanMusicHistory() {
        let ud = UserDefaults.standard
        guard !ud.bool(forKey: historyKey), ud.bool(forKey: flagKey) else { return }
        let bookIds = Set(MusicStore.books.tracks.map(\.id)).subtracting(MusicStore.shared.tracks.map(\.id))
        MusicUserData.shared.dropHistory { id in
            id.hasPrefix("pod:") || id.hasPrefix("radio:") || bookIds.contains(id)
        }
        ud.set(true, forKey: historyKey)
    }
}
