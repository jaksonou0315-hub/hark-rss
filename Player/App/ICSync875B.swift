import Foundation

// MARK: - 875 子任务 B：阅读进度+收藏+书签/划线/手动成果（reading 域）与统计（stats 域）
// 通则同 874：逐条 LWW+墓碑、首次并集、空/损坏不清空、pending 只推不应用、applying874 防回声。
// 身份：ReadingStore 书 id 里的本机源 UUID 换成网盘身份串（identityMaps874 口径），
// 本机导入书 id（i|kind|hash(文件名|大小)）本身跨设备稳定；无身份的源（Emby 等）不进同步。
// Yue 本地书按 sourceKey（文件名|字节数），绝不整文件同步 library.json（内嵌全文），只抽字段。
// 应用不了的条目（书不在本机等）记进 pendingApply，
// 下一轮不拿本地旧状态重新断言，避免把远端墓碑/新值顶回去（复活）。

struct ICReadingValue875: Codable, Equatable {
    // ReadingStore 进度（updated 在条目时间里，值里不带，免得同位置反复打新时间）
    var progChapter: Int? = nil
    var progPage: Int? = nil
    var progPages: Int? = nil
    var progFraction: Double? = nil
    var progPercent: Double? = nil
    var progDirection: String? = nil
    var progChapterFileId: String? = nil
    // Yue 本地书进度（lastRead 在条目时间里）
    var yueChapter: Int? = nil
    var yueOffset: Double? = nil
    // Yue 收藏（条目存在 = 已收藏；favoritedAt 同时作条目时间）
    var favAt: Date? = nil
    // 手动编辑字段（Yue 书名/作者/简介/出版社）与 reading.titles 改名（只用 title）
    var title: String? = nil
    var author: String? = nil
    var summary: String? = nil
    var publisher: String? = nil
    // 漫画手动覆盖表 / 手动匹配锁定
    var overlay: MYZOverlay? = nil
    var lockedSubject: Int? = nil
    var lockedName: String? = nil
    var lockedNameCN: String? = nil
    var lockedCover: String? = nil
    // 书签 / 高亮（UUID 在键里，值带全量）
    var bookmark: ReadBookmark? = nil
    var yueBookmark: YUEBookmark? = nil
    var highlight: YUEHighlight? = nil
    // 有声书书设置 / 章节书签秒数
    var audioPref: BookPrefs.Book? = nil
    var markSec: Double? = nil
    // 墨与纸本机导入漫画进度（lastReadAt 在条目时间里）
    var myzChapter: Int? = nil
    var myzPage: Int? = nil
}

struct ICStatsValue875: Codable, Equatable {
    // 按天秒数的分设备账：deviceID → 该设备累计贡献。合并取逐设备 max 再求和，
    // 同一设备重复同步不重复计数；两台同日各读各的相加，连续天数不断。
    var ledger: [String: Double]? = nil
    var finishedAt: Date? = nil   // 读完记录：并集，取最早日期
}

extension ICloudFolderSync874 {

    // MARK: 身份变换（书 id / 有声书书键）

    /// ReadBook id → 同步键。e|c|<源UUID>|<余下> 把 UUID 换身份串并把原位置打 *；
    /// i| 本机导入原样加 imp| 前缀；卷 id 的 #文件id 后缀原样保留。无身份源返回 nil。
    private func bookKeyOut875(_ id: String, _ maps: (toId: [String: String], toLocal: [String: UUID])) -> String? {
        var base = id
        var suffix = ""
        if let h = id.firstIndex(of: "#") {
            base = String(id[..<h])
            suffix = String(id[h...])
        }
        if base.hasPrefix("i|") { return "imp|" + base + suffix }
        let seg = base.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard seg.count >= 3, seg[0] == "e" || seg[0] == "c", UUID(uuidString: seg[1]) != nil,
              let identity = maps.toId[seg[1]] else { return nil }
        let rest = seg.dropFirst(2).joined(separator: "|")
        return identity + "|" + seg[0] + "|*|" + rest + suffix
    }

    /// 同步键 → 本机 ReadBook id。身份串本身可能含 |，从最长前缀试起（同 inKey874 口径）。
    private func bookKeyIn875(_ key: String, _ maps: (toId: [String: String], toLocal: [String: UUID])) -> String? {
        if key.hasPrefix("imp|") { return String(key.dropFirst(4)) }
        var cut = key.endIndex
        while let bar = key[..<cut].lastIndex(of: "|") {
            let head = String(key[..<bar])
            let rest = String(key[key.index(after: bar)...])
            if let local = maps.toLocal[head] {
                let seg = rest.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
                guard seg.count >= 3, seg[0] == "e" || seg[0] == "c", seg[1] == "*" else { return nil }
                return seg[0] + "|" + local.uuidString + "|" + seg.dropFirst(2).joined(separator: "|")
            }
            cut = bar
        }
        return nil
    }

    /// Yue 书同步键：网盘书按 ReadingStore id 变换，本地书按 sourceKey（文件名|字节数）。
    private func yueKey875(_ b: YUEBook, _ maps: (toId: [String: String], toLocal: [String: UUID])) -> String? {
        if let sk = b.sourceKey, sk.hasPrefix("hark|") {
            guard let bk = bookKeyOut875(String(sk.dropFirst(5)), maps) else { return nil }
            return "ybrg|" + bk
        }
        if let sk = b.sourceKey, !sk.isEmpty { return "yloc|" + sk }
        // 旧本地书没 sourceKey：书名|作者|章数兜底（同文件两台导入通常一致）
        return "yloc|legacy|" + b.title + "|" + b.author + "|" + String(b.chapters.count)
    }

    /// 有声书书键：多数是 艺人\u{1}专辑名（本身跨设备稳定）；带文件夹 UUID 的换身份串。
    private func albumKeyOut875(_ k: String, _ maps: (toId: [String: String], toLocal: [String: UUID])) -> String? {
        guard k.count > 37, k[k.index(k.startIndex, offsetBy: 36)] == "\u{1}",
              UUID(uuidString: String(k.prefix(36))) != nil else { return k }
        guard let identity = maps.toId[String(k.prefix(36))] else { return nil }
        return identity + "\u{1}" + String(k.dropFirst(37))
    }

    private func albumKeyIn875(_ k: String, _ maps: (toId: [String: String], toLocal: [String: UUID])) -> String? {
        guard let sep = k.firstIndex(of: "\u{1}") else { return k }
        let head = String(k[..<sep])
        let rest = String(k[k.index(after: sep)...])
        if head.hasPrefix("115:") || head.hasPrefix("dav:") || head.hasPrefix("smb:") || head.hasPrefix("cloud:") {
            guard let local = maps.toLocal[head] else { return nil }
            return local.uuidString + "\u{1}" + rest
        }
        return k
    }

    // MARK: reading 域快照（本地现状 → current/times）

    private struct ICSnap875 {
        var current: [String: ICReadingValue875] = [:]
        var times: [String: Date] = [:]
        var yueBooks: [String: YUEBook] = [:]     // yueKey → 书
        var myzLocal: [String: UUID] = [:]        // sourceKey875 → 墨与纸本机书 id
    }

    private func snapshot875(maps: (toId: [String: String], toLocal: [String: UUID])) -> ICSnap875 {
        // 桥接书单先重建：同步可能在打开阅读频道之前跑，网盘书不在 library.books 里
        // 会被误判为本地已删、打出墓碑。
        YUEBridge.resync()
        MYZBridge.resync()
        var snap = ICSnap875()
        let store = ReadingStore.shared

        // 电子书/漫画进度：Reading/progress.json（ReadingStore）为权威源，含系列卷 id
        for (id, p) in store.progress {
            guard let bk = bookKeyOut875(id, maps) else { continue }
            var v = ICReadingValue875()
            v.progChapter = p.chapter; v.progPage = p.page; v.progPages = p.pages
            v.progFraction = p.fraction; v.progPercent = p.percent
            v.progDirection = p.direction; v.progChapterFileId = p.chapterFileId
            snap.current["rprog|" + bk] = v
            snap.times["rprog|" + bk] = p.updated
        }
        // ReadingStore 书签（UUID 并集+墓碑）
        for (id, marks) in store.bookmarks {
            guard let bk = bookKeyOut875(id, maps) else { continue }
            for m in marks {
                var v = ICReadingValue875(); v.bookmark = m
                let k = "rbm|" + bk + "|" + m.id.uuidString
                snap.current[k] = v
                snap.times[k] = m.date
            }
        }
        // 改名表 reading.titles（键为书 id 或 书id#文件id）
        let titles = d.dictionary(forKey: "reading.titles") as? [String: String] ?? [:]
        for (id, t) in titles {
            guard let bk = bookKeyOut875(id, maps) else { continue }
            var v = ICReadingValue875(); v.title = t
            snap.current["rtitle|" + bk] = v
        }
        // 漫画收藏 comic.favorites（无时间戳：存在即收藏，取消靠 known 墓碑，见回报语义）
        for id in d.stringArray(forKey: "comic.favorites") ?? [] {
            guard let bk = bookKeyOut875(id, maps) else { continue }
            snap.current["cfav|" + bk] = ICReadingValue875()
        }
        // 漫画隐藏表 myz.hidden（存在即隐藏）
        for id in d.stringArray(forKey: "myz.hidden") ?? [] {
            guard let bk = bookKeyOut875(id, maps) else { continue }
            snap.current["chidden|" + bk] = ICReadingValue875()
        }
        // 漫画手动覆盖表 myz.overlays（只含手动改的字段，自动匹配结果不在里面）
        if let data = d.data(forKey: "myz.overlays"),
           let overlays = try? JSONDecoder().decode([String: MYZOverlay].self, from: data) {
            for (id, o) in overlays where !o.isEmpty {
                guard let bk = bookKeyOut875(id, maps) else { continue }
                var v = ICReadingValue875(); v.overlay = o
                snap.current["covl|" + bk] = v
            }
        }
        // 漫画手动匹配锁定（meta.json 中 locked 的才同步，自动匹配不同步）
        for (id, m) in ReadingMeta.shared.metas where m.locked {
            guard let bk = bookKeyOut875(id, maps), let subject = m.subject else { continue }
            var v = ICReadingValue875()
            v.lockedSubject = subject; v.lockedName = m.name
            v.lockedNameCN = m.nameCN; v.lockedCover = m.cover
            snap.current["clock|" + bk] = v
        }

        // Yue 电子书：只抽进度/收藏/手动编辑字段/书签/高亮，绝不整文件同步
        let yue = YUEBridge.library
        var baseline = d.dictionary(forKey: "icsync875.yueEditBaseline") as? [String: String] ?? [:]
        var baselineDirty = false
        for b in yue.books where !yue.isSample(b) {
            guard let key = yueKey875(b, maps) else { continue }
            snap.yueBooks[key] = b
            let bridged = b.sourceKey?.hasPrefix("hark|") == true
            if !bridged, let p = yue.progress[b.id], let last = p.lastRead {
                var v = ICReadingValue875()
                v.yueChapter = p.chapter; v.yueOffset = p.offset
                snap.current["yprog|" + key] = v
                snap.times["yprog|" + key] = last
            }
            if b.isFavorite {
                var v = ICReadingValue875(); v.favAt = b.favoritedAt
                snap.current["yfav|" + key] = v
                if let at = b.favoritedAt { snap.times["yfav|" + key] = at }
            }
            // 手动编辑判定：与首次见到时记下的基线比。自动联网补全只填简介/出版社
            // 且会翻 metadataFetched，这种变化吸收进基线不发布；其余字段变化按手动编辑发布。
            // 基线之前就改过的（开启同步前）识别不出来，属已知降级。
            // 网盘占位书（没打开过、章节为空）字段是占位值，打开解析后会变，不记基线不发布。
            if bridged && b.chapters.isEmpty {
                // 只跳过编辑判定，收藏/书签/高亮照常（见下）
            } else {
            let fields = [b.title, b.author, b.summary ?? "", b.publisher ?? ""]
            let fetched = b.metadataFetched ? "1" : "0"
            if let base = baseline[key] {
                let parts = base.components(separatedBy: "\u{1}")
                if parts.count == 6 {
                    let baseFields = Array(parts[0..<4])
                    let baseFetched = parts[4]
                    let applied = parts[5] == "1"
                    if fields != baseFields {
                        if fetched != baseFetched && fields[0] == baseFields[0] && fields[1] == baseFields[1] {
                            baseline[key] = (fields + [fetched, applied ? "1" : "0"]).joined(separator: "\u{1}")
                            baselineDirty = true
                        } else {
                            snap.current["yedit|" + key] = editValue875(b)
                        }
                    } else if applied {
                        // 已应用过远端编辑：条目必须留在 current 里，否则下一轮被墓碑
                        snap.current["yedit|" + key] = editValue875(b)
                    }
                }
            } else {
                baseline[key] = (fields + [fetched, "0"]).joined(separator: "\u{1}")
                baselineDirty = true
                // known 里已有远端编辑而本地没改过：不发布本地字段，等应用（pendingApply 兜底）
            }
            }
            for m in yue.bookmarks[b.id] ?? [] {
                var v = ICReadingValue875(); v.yueBookmark = m
                let k = "ybm|" + key + "|" + m.id.uuidString
                snap.current[k] = v
                snap.times[k] = m.createdAt
            }
            for h in yue.highlights[b.id] ?? [] {
                var v = ICReadingValue875(); v.highlight = h
                // 不给 times：笔记/颜色编辑后靠值变化打新时间，createdAt 会让编辑输给旧值
                snap.current["yhl|" + key + "|" + h.id.uuidString] = v
            }
        }
        if baselineDirty { d.set(baseline, forKey: "icsync875.yueEditBaseline") }

        // 墨与纸本机导入漫画：进度+收藏，按 sourceKey875 稳定键
        let myz = MYZBridge.library
        var myzDirty = false
        for i in myz.books.indices where !MYZBridge.isBridged(myz.books[i].id) {
            let b = myz.books[i]
            var key = b.sourceKey875
            if key == nil {
                // 旧数据兜底：书名|解压后字节数|页数，算一次写回，之后改名也不漂
                key = "legacy|" + b.title + "|" + String(b.bytes) + "|" + String(b.pageCount)
                myz.books[i].sourceKey875 = key
                myzDirty = true
            }
            guard let key else { continue }
            snap.myzLocal[key] = b.id
            if let p = b.progress {
                var v = ICReadingValue875()
                v.myzChapter = p.chapter; v.myzPage = p.page
                snap.current["mprog|" + key] = v
                if let at = b.lastReadAt { snap.times["mprog|" + key] = at }
            }
            if b.favorite { snap.current["mfav|" + key] = ICReadingValue875() }
        }
        if myzDirty { myz.save() }

        // 有声书：books.json 书设置（跳片头尾/归档/隐藏/置顶/标记互移）+ 章节书签
        let prefs = BookPrefs.shared
        for (k, pref) in prefs.books {
            guard let ak = albumKeyOut875(k, maps) else { continue }
            var v = ICReadingValue875(); v.audioPref = pref
            snap.current["abook|" + ak] = v
        }
        for (tid, secs) in prefs.marks {
            guard let tk = outKey874(tid, maps.toId) else { continue }
            for s in secs {
                var v = ICReadingValue875(); v.markSec = s
                snap.current["amark|" + tk + "|" + String(s.bitPattern)] = v
            }
        }
        return snap
    }

    private func editValue875(_ b: YUEBook) -> ICReadingValue875 {
        var v = ICReadingValue875()
        v.title = b.title; v.author = b.author
        v.summary = b.summary; v.publisher = b.publisher
        return v
    }

    // MARK: reading 域同步

    func syncReading875(_ root: URL) async throws -> (pending: Bool, others: [ICOtherDevice874]) {
        let maps = identityMaps874()
        let knownBefore = knownEntries874(.reading, as: ICReadingValue875.self)
        let snap = snapshot875(maps: maps)
        var current = snap.current
        var times = snap.times
        // 上一轮没应用成的条目：本地旧状态不重新断言，免得顶掉远端新值/墓碑
        let pendingApply = Set(d.stringArray(forKey: "icsync875.readingPendingApply") ?? [])
        for k in pendingApply {
            guard let cur = current[k] else { continue }
            if let ke = knownBefore[k], !ke.deleted, ke.value == cur { continue }
            current[k] = nil
            times[k] = nil
        }
        // C2/C1：待对齐条目 carry 不墓碑（第二轮也不删）；书/源不在本机
        // 表示不了的 known 条目同样 carry；整类本地为空疑似读失败 carry（C7）
        var carry875B: Set<String> = pendingApply
        let classPrefixes875B = ["rprog|", "rbm|", "rtitle|", "cfav|", "chidden|",
                                 "covl|", "clock|", "yprog|", "yfav|", "ybm|", "yhl|",
                                 "mprog|", "mfav|", "abook|", "amark|"]
        let emptyClasses875B = classPrefixes875B.filter { prefix in
            !snap.current.keys.contains { $0.hasPrefix(prefix) }
        }
        for (k, e) in knownBefore where !e.deleted && current[k] == nil {
            if !manualSync874, emptyClasses875B.contains(where: { k.hasPrefix($0) }) {
                carry875B.insert(k); continue
            }
            guard let bar = k.firstIndex(of: "|") else { continue }
            let kind = String(k[..<bar])
            let rest = String(k[k.index(after: bar)...])
            switch kind {
            case "rprog", "rtitle", "cfav", "chidden", "covl", "clock":
                if bookKeyIn875(rest, maps) == nil { carry875B.insert(k) }
            case "rbm":
                if let cut = rest.lastIndex(of: "|"),
                   bookKeyIn875(String(rest[..<cut]), maps) == nil { carry875B.insert(k) }
            case "yprog", "yfav", "yedit":
                if snap.yueBooks[rest] == nil { carry875B.insert(k) }
            case "ybm", "yhl":
                if let cut = rest.lastIndex(of: "|"),
                   snap.yueBooks[String(rest[..<cut])] == nil { carry875B.insert(k) }
            case "mprog", "mfav":
                if snap.myzLocal[rest] == nil { carry875B.insert(k) }
            case "abook":
                if albumKeyIn875(rest, maps) == nil { carry875B.insert(k) }
            case "amark":
                if let cut = rest.lastIndex(of: "|"),
                   inKey874(String(rest[..<cut]), maps.toLocal) == nil { carry875B.insert(k) }
            default:
                break
            }
        }
        if !carry875B.isEmpty { pendingAlign874 += carry875B.count }
        if !manualSync874, !emptyClasses875B.isEmpty,
           knownBefore.keys.contains(where: { k in emptyClasses875B.contains { k.hasPrefix($0) } }) {
            blockedDomains874.insert(ICSyncDomain874.reading.rawValue)
        }
        let r = await mergeDomain874(.reading, root: root, current: current,
                                     currentTimes: times, carry: carry875B)
        if !r.pending { await applyReading875(r.merged, maps: maps) }
        saveKnown874(.reading, r.merged)
        try await publish874(.reading, root: root, entries: r.merged)
        // pending 时不重算 pendingApply（C2：没应用就全记待对齐，下一轮
        // 本地值被剥掉又被墓碑）；保留上一轮名单等文件下载完
        if r.pending { return (r.pending, r.others) }
        // 重算 pendingApply：合并结果与应用后本地现状不一致的条目记下
        let after = snapshot875(maps: maps)
        var still: [String] = []
        for (k, e) in r.merged {
            let cur = after.current[k]
            if e.deleted {
                if cur != nil { still.append(k) }
            } else if cur != e.value {
                // clock 应用后详情字段会被拉全、yfav 本地 favoritedAt 可能为 nil：
                // 主体一致即算应用成功，不进 pending（否则永久压住本地后续修改）
                if k.hasPrefix("clock|"), cur?.lockedSubject != nil,
                   cur?.lockedSubject == e.value?.lockedSubject { continue }
                if k.hasPrefix("yfav|"), cur != nil { continue }
                still.append(k)
            }
        }
        d.set(still, forKey: "icsync875.readingPendingApply")
        return (r.pending, r.others)
    }

    // MARK: reading 域应用

    private func applyReading875(_ merged: [String: ICSyncEntry874<ICReadingValue875>],
                                 maps: (toId: [String: String], toLocal: [String: UUID])) async {
        applying874 = true
        defer { applying874 = false }
        let store = ReadingStore.shared
        let yue = YUEBridge.library
        let myz = MYZBridge.library
        // 应用用的键→书映射（与快照同一口径）
        var yueBooks: [String: YUEBook] = [:]
        for b in yue.books where !yue.isSample(b) {
            if let key = yueKey875(b, maps) { yueBooks[key] = b }
        }
        var myzLocal: [String: UUID] = [:]
        for b in myz.books where !MYZBridge.isBridged(b.id) {
            if let key = b.sourceKey875 { myzLocal[key] = b.id }
        }
        var yueDirty = false
        var myzDirty = false
        var comicFavIDs: [String]? = nil

        for (k, e) in merged {
            guard let bar = k.firstIndex(of: "|") else { continue }
            let kind = String(k[..<bar])
            let rest = String(k[k.index(after: bar)...])
            let v = e.value
            switch kind {
            case "rprog":
                guard let id = bookKeyIn875(rest, maps) else { continue }
                let local = store.prog(id)
                if e.deleted {
                    if let local, e.updatedAt > local.updated { store.clearProgress(id) }
                } else if let v, local == nil || e.updatedAt > (local?.updated ?? .distantPast) {
                    var p = ReadProgress()
                    p.chapter = v.progChapter ?? 0; p.page = v.progPage ?? 0
                    p.pages = v.progPages ?? 0; p.fraction = v.progFraction ?? 0
                    p.percent = v.progPercent ?? 0; p.direction = v.progDirection
                    p.chapterFileId = v.progChapterFileId
                    // setProgress 会把 updated 打成现在；值与 known 相同下一轮不重新打时间，
                    // LWW 不受影响，只是继续阅读排序按应用时刻。书不在本机也先存，扫到即接上。
                    store.setProgress(id, p)
                }
            case "rbm":
                guard let cut = rest.lastIndex(of: "|"),
                      let id = bookKeyIn875(String(rest[..<cut]), maps),
                      let mid = UUID(uuidString: String(rest[rest.index(after: cut)...])) else { continue }
                if e.deleted {
                    if store.marks(id).contains(where: { $0.id == mid }) { store.removeMark(id, mid) }
                } else if let m = v?.bookmark, !store.marks(id).contains(where: { $0.id == mid }) {
                    store.addMark(id, m)
                }
            case "rtitle":
                guard let id = bookKeyIn875(rest, maps) else { continue }
                var titles = d.dictionary(forKey: "reading.titles") as? [String: String] ?? [:]
                if e.deleted {
                    // 只能删表项；已显示的改名要等重扫才 revert（removeTitle875 内已注明降级）
                    store.removeTitle875(id)
                } else if let t = v?.title, titles[id] != t {
                    store.rename(id, t)
                }
            case "cfav":
                if comicFavIDs == nil {
                    // 无身份源、以及合并结果里根本没有该键（未应用/待对齐）
                    // 的本地收藏保留；只有明确墓碑才删（C2 全量应用不清本地）
                    comicFavIDs = (d.stringArray(forKey: "comic.favorites") ?? [])
                        .filter { id in
                            guard let bk = bookKeyOut875(id, maps) else { return true }
                            return merged["cfav|" + bk] == nil
                        }
                }
                if !e.deleted, let id = bookKeyIn875(rest, maps), comicFavIDs?.contains(id) == false {
                    comicFavIDs?.append(id)
                }
            case "chidden", "covl":
                // 隐藏表 / 覆盖表在循环后按 merged 全量应用（见下方 applyHidden875 /
                // applyOverlays875），逐条分支不处理。
                continue
            case "clock":
                guard let id = bookKeyIn875(rest, maps) else { continue }
                let local = ReadingMeta.shared.metas[id]
                if e.deleted {
                    if local?.locked == true, let b = store.book(id) { ReadingMeta.shared.unlock(b) }
                } else if let subject = v?.lockedSubject,
                          !(local?.locked == true && local?.subject == subject) {
                    let cand = BgmCandidate(id: subject, name: v?.lockedName ?? "",
                                            nameCN: v?.lockedNameCN ?? "", image: v?.lockedCover,
                                            date: nil, volumes: nil, series: false, aliases: [])
                    await ReadingMeta.shared.lock(id, cand)   // 内部会按 subject 拉详情补全
                }
            case "yprog":
                guard let b = yueBooks[rest] else { continue }
                let local = yue.progress[b.id]
                if e.deleted {
                    if let last = local?.lastRead, e.updatedAt > last {
                        yue.progress[b.id] = nil; yueDirty = true
                    }
                } else if let v, e.updatedAt > (local?.lastRead ?? .distantPast) {
                    yue.progress[b.id] = YUEProgress(chapter: v.yueChapter ?? 0,
                                                     offset: v.yueOffset ?? 0, lastRead: e.updatedAt)
                    yueDirty = true
                }
            case "yfav", "yedit":
                guard let b = yueBooks[rest],
                      let i = yue.books.firstIndex(where: { $0.id == b.id }) else { continue }
                var nb = yue.books[i]
                if kind == "yfav" {
                    let want = !e.deleted
                    if nb.isFavorite != want {
                        nb.isFavorite = want
                        nb.favoritedAt = want ? (v?.favAt ?? e.updatedAt) : nil
                        yue.books[i] = nb
                        YUEBridge.didUpdate(nb)   // 网盘书收藏写 drive.json，本地书为空操作
                        yueDirty = true
                    }
                } else if e.deleted {
                    // 编辑墓碑（多半是别台删了书）：不还原字段，把基线重置为现状，
                    // 之后本地再编辑能正常发布，不被 pendingApply 永久压住
                    var baseline = d.dictionary(forKey: "icsync875.yueEditBaseline") as? [String: String] ?? [:]
                    let fields = [nb.title, nb.author, nb.summary ?? "", nb.publisher ?? ""]
                    baseline[rest] = (fields + [nb.metadataFetched ? "1" : "0", "0"]).joined(separator: "\u{1}")
                    d.set(baseline, forKey: "icsync875.yueEditBaseline")
                } else if let v {
                    let changed = nb.title != (v.title ?? nb.title) || nb.author != (v.author ?? nb.author) ||
                        nb.summary != v.summary || nb.publisher != v.publisher
                    if changed {
                        if let t = v.title { nb.title = t }
                        if let a = v.author { nb.author = a }
                        nb.summary = v.summary
                        nb.publisher = v.publisher
                        yue.books[i] = nb
                        YUEBridge.didUpdate(nb)
                        yueDirty = true
                    }
                    var baseline = d.dictionary(forKey: "icsync875.yueEditBaseline") as? [String: String] ?? [:]
                    let fields = [nb.title, nb.author, nb.summary ?? "", nb.publisher ?? ""]
                    baseline[rest] = (fields + [nb.metadataFetched ? "1" : "0", "1"]).joined(separator: "\u{1}")
                    d.set(baseline, forKey: "icsync875.yueEditBaseline")
                }
            case "ybm", "yhl":
                guard let cut = rest.lastIndex(of: "|"),
                      let b = yueBooks[String(rest[..<cut])],
                      let mid = UUID(uuidString: String(rest[rest.index(after: cut)...])) else { continue }
                if kind == "ybm" {
                    var list = yue.bookmarks[b.id] ?? []
                    if e.deleted {
                        let n = list.count
                        list.removeAll { $0.id == mid }
                        if list.count != n { yue.bookmarks[b.id] = list; yueDirty = true }
                    } else if let m = v?.yueBookmark, !list.contains(where: { $0.id == mid }) {
                        list.append(m); yue.bookmarks[b.id] = list; yueDirty = true
                    }
                } else {
                    var list = yue.highlights[b.id] ?? []
                    if e.deleted {
                        let n = list.count
                        list.removeAll { $0.id == mid }
                        if list.count != n { yue.highlights[b.id] = list; yueDirty = true }
                    } else if let h = v?.highlight {
                        if let i = list.firstIndex(where: { $0.id == mid }) {
                            if list[i] != h { list[i] = h; yue.highlights[b.id] = list; yueDirty = true }
                        } else {
                            list.append(h); yue.highlights[b.id] = list; yueDirty = true
                        }
                    }
                }
            case "mprog", "mfav":
                guard let bid = myzLocal[rest],
                      let i = myz.books.firstIndex(where: { $0.id == bid }) else { continue }
                if kind == "mfav" {
                    if myz.books[i].favorite == e.deleted {
                        myz.books[i].favorite = !e.deleted
                        myzDirty = true
                    }
                } else if e.deleted {
                    if let at = myz.books[i].lastReadAt, e.updatedAt > at {
                        myz.books[i].progress = nil
                        myz.books[i].lastReadAt = nil
                        myzDirty = true
                    }
                } else if let v, e.updatedAt > (myz.books[i].lastReadAt ?? .distantPast) {
                    myz.books[i].progress = ReadingProgress(chapter: v.myzChapter ?? 0, page: v.myzPage ?? 0)
                    myz.books[i].lastReadAt = e.updatedAt
                    myzDirty = true
                }
            case "abook":
                guard let key = albumKeyIn875(rest, maps) else { continue }
                if e.deleted {
                    if BookPrefs.shared.books[key] != nil {
                        BookPrefs.shared.update(key) { $0 = BookPrefs.Book() }
                    }
                } else if let pref = v?.audioPref, BookPrefs.shared.get(key) != pref {
                    BookPrefs.shared.update(key) { $0 = pref }
                }
            case "amark":
                guard let cut = rest.lastIndex(of: "|"),
                      let tid = inKey874(String(rest[..<cut]), maps.toLocal) else { continue }
                let sec: Double
                if let s = v?.markSec {
                    sec = s
                } else if let bits = UInt64(String(rest[rest.index(after: cut)...])) {
                    sec = Double(bitPattern: bits)
                } else { continue }
                if e.deleted {
                    BookPrefs.shared.removeMark(tid, sec)
                } else if !(BookPrefs.shared.marks[tid] ?? []).contains(sec) {
                    BookPrefs.shared.addMark(tid, sec)
                }
            default:
                continue
            }
        }
        if let ids = comicFavIDs {
            let old = Set(d.stringArray(forKey: "comic.favorites") ?? [])
            if old != Set(ids) { d.set(ids, forKey: "comic.favorites") }
        }
        // 875 漫画隐藏表 / 手动覆盖表全量应用：合并结果里能映射回本机的条目
        // 加上本机无身份源的本地条目（保留不被清掉），整表交给 MYZBridge
        var hidden875 = Set((d.stringArray(forKey: "myz.hidden") ?? [])
            .filter { id in
                guard let bk = bookKeyOut875(id, maps) else { return true }
                return merged["chidden|" + bk] == nil   // 无记录不删，墓碑才删
            })
        for (k, e) in merged where k.hasPrefix("chidden|") && !e.deleted {
            if let id = bookKeyIn875(String(k.dropFirst(8)), maps) { hidden875.insert(id) }
        }
        MYZBridge.applyHidden875(hidden875)
        var overlays875: [String: MYZOverlay] = [:]
        if let data = d.data(forKey: "myz.overlays"),
           let cur = try? JSONDecoder().decode([String: MYZOverlay].self, from: data) {
            for (id, o) in cur {
                guard let bk = bookKeyOut875(id, maps) else { overlays875[id] = o; continue }
                if merged["covl|" + bk] == nil { overlays875[id] = o }
            }
        }
        for (k, e) in merged where k.hasPrefix("covl|") && !e.deleted {
            if let id = bookKeyIn875(String(k.dropFirst(5)), maps), let o = e.value?.overlay {
                overlays875[id] = o
            }
        }
        MYZBridge.applyOverlays875(overlays875)
        if yueDirty { yue.save() }
        if myzDirty { myz.save() }
        // 桥接书单按新进度/收藏/改名重建（网盘漫画 favorite、电子书进度带进阅）
        MYZBridge.resync()
        YUEBridge.resync()
    }

    // MARK: stats 域（分设备账求和，禁 LWW；自写合并）

    func syncStats875(_ root: URL) async throws -> (pending: Bool, others: [ICOtherDevice874]) {
        let maps = identityMaps874()
        YUEBridge.resync()
        let stats = YUEBridge.stats
        // 本地现状：电子书按天秒数 / 有声书按天秒数 / 读完记录
        var localTotals: [String: Double] = [:]
        for (day, sec) in stats.seconds where sec > 0 { localTotals["rday|" + day] = Double(sec) }
        let listenDays = d.dictionary(forKey: "book.listen.days.v1") as? [String: Double] ?? [:]
        for (day, sec) in listenDays where sec > 0 { localTotals["aday|" + day] = sec }
        var finishedLocal: [String: Date] = [:]   // yueKey → 读完日期
        var yueBooks: [String: YUEBook] = [:]
        for b in YUEBridge.library.books where !YUEBridge.library.isSample(b) {
            if let key = yueKey875(b, maps) { yueBooks[key] = b }
        }
        for (uuid, date) in stats.finished {
            // finished 以 Yue 书 UUID 为键；书已不在库里就映射不出稳定键，只留本地（回报降级）
            if let pair = yueBooks.first(where: { $0.value.id == uuid }) {
                finishedLocal[pair.key] = date
            }
        }
        // 本机贡献账：本地总量相对上轮已记总量的增量记到本机名下。
        // 首次开启时已记总量为 0，历史秒数全记本机——两台各记各的，求和即总量。
        var mine = d.dictionary(forKey: "icsync875.statsMine") as? [String: Double] ?? [:]
        var applied = d.dictionary(forKey: "icsync875.statsApplied") as? [String: Double] ?? [:]
        // H12 重装清 UD 翻倍防护：账本基线丢了就从 known 总量重建 applied，
        // 本地总量里已含别台/旧身份贡献的部分不再记到本机名下重复求和
        if applied.isEmpty {
            for (k, e) in knownEntries874(.stats, as: ICStatsValue875.self) where !e.deleted {
                let total = (e.value?.ledger ?? [:]).values.reduce(0, +)
                if total > 0 { applied[k] = total }
            }
        }
        for (k, total) in localTotals {
            let delta = total - (applied[k] ?? 0)
            if delta > 0 { mine[k, default: 0] += delta }
            applied[k] = total
        }
        // 合并：known + 全部设备记录 + 本机账，ledger 逐设备取 max，读完取最早
        var merged = knownEntries874(.stats, as: ICStatsValue875.self)
        let (records, pending, blocked875B) = await readRecords874(.stats, root: root, as: ICStatsValue875.self)
        if blocked875B { blockedDomains874.insert(ICSyncDomain874.stats.rawValue) }
        var others: [ICOtherDevice874] = []
        for rec in records {
            if rec.deviceID != deviceID874 {
                others.append(ICOtherDevice874(id: rec.deviceID, name: rec.deviceName, updatedAt: rec.updatedAt))
            }
            guard let payload = rec.payload else { continue }
            for (k, e) in payload.entries where !e.deleted {
                merged[k] = combineStats875(merged[k], e)
            }
        }
        let myID = deviceID874.uuidString
        for (k, sec) in mine where sec > 0 {
            var v = ICStatsValue875()
            v.ledger = [myID: sec]
            let entry = ICSyncEntry874(updatedAt: Date(), deleted: false, value: v)
            merged[k] = combineStats875(merged[k], entry)
        }
        for (key, date) in finishedLocal {
            var v = ICStatsValue875()
            v.finishedAt = date
            let entry = ICSyncEntry874(updatedAt: date, deleted: false, value: v)
            merged["rfin|" + key] = combineStats875(merged["rfin|" + key], entry)
        }
        // 有声书按天记录本机只留约 400 天，账本同口径剪掉更早的，免得无限长
        let cutoff = YUEReadingStats.key(Calendar.current.date(byAdding: .day, value: -400, to: Date()) ?? Date())
        merged = merged.filter { k, _ in
            !k.hasPrefix("aday|") || String(k.dropFirst(5)) >= cutoff
        }
        saveKnown874(.stats, merged)
        try await publish874(.stats, root: root, entries: merged)
        if !pending {
            applying874 = true
            // 应用电子书按天秒数：只补差额（add 按天累加），重复同步差额为 0 不重复计数
            for (k, e) in merged where k.hasPrefix("rday|") && !e.deleted {
                let day = String(k.dropFirst(5))
                let total = (e.value?.ledger ?? [:]).values.reduce(0, +)
                let local = Double(stats.seconds[day] ?? 0)
                let delta = total - local
                if delta >= 1, let date = dayDate875(day) {
                    stats.add(seconds: Int(delta), on: date)
                    applied[k] = Double(stats.seconds[day] ?? 0)
                }
            }
            // 有声书按天秒数 aday：merged 总量逐天取大应用；applied 同步推进，
            // 免得下一轮把别台秒数当成本机增量重复记账
            var adayTotals875: [String: Double] = [:]
            for (k, e) in merged where k.hasPrefix("aday|") && !e.deleted {
                adayTotals875[String(k.dropFirst(5))] = (e.value?.ledger ?? [:]).values.reduce(0, +)
            }
            AudiobookListenLog.shared.applyDays875(adayTotals875)
            for (day, total) in adayTotals875 {
                applied["aday|" + day] = max(applied["aday|" + day] ?? 0, total)
            }
            // 读完记录：按真实读完日期应用（并集取最早，跨年不串年）
            for (k, e) in merged where k.hasPrefix("rfin|") && !e.deleted {
                let key = String(k.dropFirst(5))
                guard let b = yueBooks[key] else { continue }
                stats.applyFinished875(b.id, e.value?.finishedAt ?? e.updatedAt)
            }
            applying874 = false
        }
        d.set(mine, forKey: "icsync875.statsMine")
        d.set(applied, forKey: "icsync875.statsApplied")
        return (pending, others)
    }

    private func combineStats875(_ a: ICSyncEntry874<ICStatsValue875>?,
                                 _ b: ICSyncEntry874<ICStatsValue875>) -> ICSyncEntry874<ICStatsValue875> {
        guard let a, let av = a.value, let bv = b.value else { return b }
        var v = ICStatsValue875()
        var ledger = av.ledger ?? [:]
        for (dev, sec) in bv.ledger ?? [:] { ledger[dev] = max(ledger[dev] ?? 0, sec) }
        v.ledger = ledger.isEmpty ? nil : ledger
        switch (av.finishedAt, bv.finishedAt) {
        case let (x?, y?): v.finishedAt = min(x, y)
        case let (x?, nil): v.finishedAt = x
        case let (nil, y?): v.finishedAt = y
        case (nil, nil): v.finishedAt = nil
        }
        let changed = v != av
        return ICSyncEntry874(updatedAt: changed ? max(a.updatedAt, b.updatedAt) : a.updatedAt,
                              deleted: false, value: v)
    }

    private func dayDate875(_ day: String) -> Date? {
        let parts = day.split(separator: "-").compactMap { Int($0) }
        guard parts.count == 3 else { return nil }
        var c = DateComponents()
        c.year = parts[0]; c.month = parts[1]; c.day = parts[2]; c.hour = 12
        return Calendar.current.date(from: c)
    }
}
