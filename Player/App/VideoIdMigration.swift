import Foundation

/// 1.23.202 V7：本地 / SMB / WebDAV 等文件源的文件 id 是路径，改名上层文件夹或挪位置后 id 就变了，
/// 进度、已看、拆分、移除、播放器坏文件记录全丢。重扫后用「同一文件源 + 文件名 + 大小」把旧 id 对上新 id：
/// 只有一对一（同签名旧的只消失一个、新的只出现一个）才迁移；迁移前先把相关数据整份备份到 Application Support，
/// 备份失败就不迁移；迁移只「复制到新 id」，旧 id 的数据原样保留，所以失败也不会丢东西。只管影视片库。
enum VideoIdMigration {
    nonisolated static func sig(_ sid: UUID, _ f: RemoteFile) -> String? {
        guard !f.isDir, f.size > 0, !f.name.isEmpty else { return nil }
        return sid.uuidString + "|" + f.name.lowercased() + "|" + String(f.size)
    }
    /// 被「从媒体库中移除」的文件的签名 → 当时的文件 id。buildItems 用它让改了路径的同一个文件继续保持移除
    nonisolated static let excludedSigKey = "lib.excludedSig"
    nonisolated static func excludedSigs() -> [String: String] {
        (UserDefaults.standard.dictionary(forKey: excludedSigKey) as? [String: String]) ?? [:]
    }
    @MainActor static func rememberExcluded(_ files: [LibraryFile]) {
        var m = excludedSigs()
        for f in files { if let s = sig(f.sourceId, f.file) { m[s] = f.id } }
        if m.count > 5000 { for k in Array(m.keys).prefix(m.count - 5000) { m[k] = nil } }
        UserDefaults.standard.set(m, forKey: excludedSigKey)
    }

    /// old → new library items; returns how many files were migrated.
    @MainActor @discardableResult
    static func migrate(old: [LibraryItem], new: [LibraryItem]) -> Int {
        let newIds = Set(new.lazy.flatMap { $0.files.map(\.id) })
        let oldIds = Set(old.lazy.flatMap { $0.files.map(\.id) })
        var lost: [String: [LibraryFile]] = [:], added: [String: [LibraryFile]] = [:]
        for it in old { for f in it.files where !newIds.contains(f.id) { if let s = sig(f.sourceId, f.file) { lost[s, default: []].append(f) } } }
        guard !lost.isEmpty else { return 0 }
        for it in new { for f in it.files where !oldIds.contains(f.id) { if let s = sig(f.sourceId, f.file), lost[s] != nil { added[s, default: []].append(f) } } }
        var pairs: [(LibraryFile, LibraryFile)] = []
        for (s, a) in added where a.count == 1 { if let l = lost[s], l.count == 1 { pairs.append((l[0], a[0])) } }
        guard !pairs.isEmpty else { return 0 }
        let d = UserDefaults.standard
        guard backup(pairs.map(\.0.id)) else {
            ScanLog.fail(.scan, "文件 id 迁移：备份失败，跳过本次迁移（\(pairs.count) 个文件）")
            return 0
        }
        let marks = ItemMarks.shared
        var watched = marks.watched
        var split = LibraryStore.splitFiles()
        var bn = EngineChooser.badNative, br = EngineChooser.badRemux
        for (o, n) in pairs {
            // 进度：新 id 没有进度时才复制（不覆盖新进度），旧的留着
            if d.object(forKey: "resume." + n.id) == nil, let v = d.object(forKey: "resume." + o.id) {
                d.set(v, forKey: "resume." + n.id)
                if let t = d.object(forKey: "resume.total." + o.id) { d.set(t, forKey: "resume.total." + n.id) }
                if let a = d.object(forKey: "resume.at." + o.id) { d.set(a, forKey: "resume.at." + n.id) }
            }
            if watched.contains(o.id) { watched.insert(n.id) }
            if let k = split[o.id], split[n.id] == nil { split[n.id] = k }
            if bn.contains(o.file.id) { bn.insert(n.file.id) }
            if br.contains(o.file.id) { br.insert(n.file.id) }
        }
        if watched != marks.watched { marks.watched = watched }
        d.set(split, forKey: LibraryStore.splitKey)
        if bn != EngineChooser.badNative { EngineChooser.badNative = bn; d.set(Array(bn.suffix(500)), forKey: "native.bad") }
        if br != EngineChooser.badRemux { EngineChooser.badRemux = br; d.set(Array(br.suffix(500)), forKey: "remux.bad") }
        NotificationCenter.default.post(name: .resumeChanged, object: nil)
        ScanLog.log(.scan, "文件路径变了：按 文件名+大小 迁移了 \(pairs.count) 个文件的进度 / 已看 / 拆分记录（旧记录保留，已备份）")
        return pairs.count
    }

    /// 迁移前把影视相关的用户数据整份存一份 plist（只保留最近 5 份）。
    @MainActor private static func backup(_ ids: [String]) -> Bool {
        let d = UserDefaults.standard
        var dump: [String: Any] = ["at": Date(), "migratedFrom": ids]
        for k in ["marks.watched", LibraryStore.splitKey, "lib.excluded", excludedSigKey, "native.bad", "remux.bad", "lib.overrides"] {
            if let v = d.object(forKey: k) { dump[k] = v }
        }
        var resume: [String: Any] = [:]
        for (k, v) in d.dictionaryRepresentation() where k.hasPrefix("resume.") { resume[k] = v }
        dump["resume"] = resume
        do {
            let dir = try FileManager.default.url(for: .applicationSupportDirectory, in: .userDomainMask, appropriateFor: nil, create: true)
                .appendingPathComponent("VideoIdBackup", isDirectory: true)
            try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            let data = try PropertyListSerialization.data(fromPropertyList: dump, format: .binary, options: 0)
            try data.write(to: dir.appendingPathComponent("backup-\(Int(Date().timeIntervalSince1970)).plist"), options: .atomic)
            let old = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: nil))?
                .filter { $0.pathExtension == "plist" }.sorted { $0.lastPathComponent > $1.lastPathComponent } ?? []
            for u in old.dropFirst(5) { try? FileManager.default.removeItem(at: u) }
            return true
        } catch { return false }
    }
}
