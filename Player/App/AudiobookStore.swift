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
    /// 914 MV 单独存 mvs、不进 tracks（不污染歌曲/专辑统计）；但收藏/歌单/最近播放
    /// 存的是 id，读取 resolve 必须含 MV，不然 MV 存得进、读不出（计数与列表对不上、
    /// 歌单还误报「没添加的文件源」）。按 id 读取一律用这个，统计/分组仍用 allTracks。
    static var allTracksWithMVs914: [MusicTrack] { allTracks + shared.mvs + books.mvs }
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
        let inBooks = books.idIndex.contains(id), inMusic = shared.idIndex.contains(id)   // A16
        if inBooks && inMusic, let fid = shared.owningFolder(of: id), let s = store(folderId: fid) { return s }
        return inBooks ? books : inMusic ? shared : nil
    }
    static func store(ofAlbum key: String) -> MusicStore? {
        if books.tracks.contains(where: { $0.albumKey == key }) { return books }
        if shared.tracks.contains(where: { $0.albumKey == key }) { return shared }
        return nil
    }
    static func track(_ id: String) -> MusicTrack? {
        if let t = store(ofTrack: id)?.tracks.first(where: { $0.id == id }) { return t }
        // 914 MV 不在 tracks 里，按 id 读（收藏/歌单/队列刷新）要能读到 MV
        return shared.mvs.first { $0.id == id } ?? books.mvs.first { $0.id == id }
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
        // 2) A6 读当前文件（重试时备份之后新加的歌不丢）；当前文件读不出才用备份。坏的分源文件跳过并记下，绝不覆盖 / 删除它
        let dec = JSONDecoder()
        var folders: [MusicFolder] = [], tracks: [MusicTrack] = []
        var badFiles = Set<String>()
        func readAll(_ root: URL, folders fURL: URL, tracks tURL: URL, legacy lURL: URL) -> Bool {
            if let d = try? Data(contentsOf: lURL), let s = try? dec.decode(Saved.self, from: d) {
                folders = s.folders; tracks = s.tracks; return true
            }
            guard let d = try? Data(contentsOf: fURL), let f = try? dec.decode([MusicFolder].self, from: d) else { return false }
            folders = f; tracks = []; badFiles = []
            for n in ((try? fm.contentsOfDirectory(atPath: tURL.path)) ?? []) where n.hasSuffix(".json") {
                guard let d = try? Data(contentsOf: tURL.appendingPathComponent(n)), let t = try? dec.decode([MusicTrack].self, from: d) else {
                    badFiles.insert(n); NSLog("Hark 有声书拆分：跳过读不出的 %@", n); continue
                }
                tracks += t
            }
            return true
        }
        // 备份和当前文件合并（当前的优先）：上次中途失败时当前文件可能缺有声书，备份补回；备份之后新加的歌也保留
        var okB = readAll(backup, folders: backup.appendingPathComponent("folders.json"), tracks: backup.appendingPathComponent("Tracks", isDirectory: true),
                          legacy: backup.appendingPathComponent("music.json"))
        let bF = folders, bT = tracks
        badFiles = []
        let okC = readAll(music, folders: oldFolders, tracks: oldTracks, legacy: legacy)
        if !okC { folders = []; tracks = [] }
        okB = okB || okC
        guard okB else { return }
        let haveF = Set(folders.map(\.id)), haveT = Set(tracks.map(\.id))
        folders += bF.filter { !haveF.contains($0.id) }
        tracks += bT.filter { !haveT.contains($0.id) }
        let bookIds = Set(folders.filter { $0.k == .audiobook }.map(\.id))
        guard !bookIds.isEmpty else {      // 没有有声书文件夹：音乐库原样不动，备份也不用留
            try? fm.removeItem(at: backup)
            ud.set(true, forKey: flagKey); return
        }
        let bookFolders = folders.filter { bookIds.contains($0.id) }, musicFolders = folders.filter { !bookIds.contains($0.id) }
        let bookTracks = tracks.filter { bookIds.contains($0.folderId) }, musicTracks = tracks.filter { !bookIds.contains($0.folderId) }
        // 3) 写有声书库，读回来核对
        let enc = JSONEncoder()
        // A6 先在临时目录写完整、读回核对，再整体替换
        let bt = books.appendingPathComponent("Tracks", isDirectory: true)
        let btTmp = books.appendingPathComponent("Tracks.tmp", isDirectory: true)
        try? fm.removeItem(at: btTmp)
        guard (try? fm.createDirectory(at: btTmp, withIntermediateDirectories: true)) != nil else { return }
        for (sid, ts) in Dictionary(grouping: bookTracks, by: \.sourceId) {
            guard let d = try? enc.encode(ts), (try? d.write(to: btTmp.appendingPathComponent(sid.uuidString + ".json"), options: .atomic)) != nil else { return }
        }
        var back = 0
        for n in ((try? fm.contentsOfDirectory(atPath: btTmp.path)) ?? []) where n.hasSuffix(".json") {
            back += (try? Data(contentsOf: btTmp.appendingPathComponent(n))).flatMap { try? dec.decode([MusicTrack].self, from: $0) }?.count ?? 0
        }
        guard back == bookTracks.count else { return }
        guard let fd = try? enc.encode(bookFolders), (try? fd.write(to: books.appendingPathComponent("folders.json"), options: .atomic)) != nil else { return }
        if fm.fileExists(atPath: bt.path) {
            guard (try? fm.replaceItemAt(bt, withItemAt: btTmp)) != nil else { return }
        } else {
            guard (try? fm.moveItem(at: btTmp, to: bt)) != nil else { return }
        }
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
        // 5) 音乐库只留音乐 / 环境音：曲目先写进临时目录（读不出的坏文件原样带过去），完整后再换掉，最后才写 folders.json
        let groups = Dictionary(grouping: musicTracks, by: \.sourceId)
        let mtTmp = music.appendingPathComponent("Tracks.tmp", isDirectory: true)
        try? fm.removeItem(at: mtTmp)
        guard (try? fm.createDirectory(at: mtTmp, withIntermediateDirectories: true)) != nil else { return }
        for (sid, ts) in groups {
            let n = sid.uuidString + ".json"
            if badFiles.contains(n) { continue }
            guard let d = try? enc.encode(ts), (try? d.write(to: mtTmp.appendingPathComponent(n), options: .atomic)) != nil else { return }
        }
        for n in badFiles where fm.fileExists(atPath: oldTracks.appendingPathComponent(n).path) {
            guard (try? fm.copyItem(at: oldTracks.appendingPathComponent(n), to: mtTmp.appendingPathComponent(n))) != nil else { return }
        }
        if fm.fileExists(atPath: oldTracks.path) {
            guard (try? fm.replaceItemAt(oldTracks, withItemAt: mtTmp)) != nil else { return }
        } else {
            guard (try? fm.moveItem(at: mtTmp, to: oldTracks)) != nil else { return }
        }
        guard let md = try? enc.encode(musicFolders), (try? md.write(to: oldFolders, options: .atomic)) != nil else { return }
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
