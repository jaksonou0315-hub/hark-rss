import Foundation
import Combine

// MARK: - 875 子任务 A：播客订阅 + 电台（podcastRadio 域），
// 以及有声书/播客进度并入 progress 域的键映射与应用（syncProgress874 在核心文件里调用这里）。
// 通则同 874：逐条 LWW + 墓碑、首次并集、空/损坏不清空、pending 只推不应用、
// applying874 包住写本地防回声。本机表示不了的已知条目（没订的节目、台还没刷新出来）
// 带回 current 参与合并，绝不因为「本地没有」被误打墓碑删到别台。

struct ICPodRadioValue875: Codable, Equatable {
    var show: PodcastShow? = nil      // 播客订阅（已剥 episodes 缓存与本机状态）
    var station: RadioStation? = nil  // 电台自加台（subId=nil 的手动台）
    var sub: RadioSub? = nil          // 电台订阅（只同步 url+name，台本机重拉）
    var order: Int? = nil             // 收藏/最近的顺序（越小越前）
    var at: Date? = nil               // 最近收听时间 / 最近清除水位
}

/// start875A 的订阅持有者（extension 不能存属性）
@MainActor
private final class ICSync875AObserver {
    static let shared = ICSync875AObserver()
    var started875 = false
    var cancellables875: Set<AnyCancellable> = []
}

extension ICloudFolderSync874 {

    /// 875A 本地变化触发：播客/电台/有声书+播客进度变化 → 防抖推送。
    /// 协调者在 start874 里接线调用一次即可（幂等）。直播最近走已有的
    /// LiveTVStore816.objectWillChange 订阅；进前台拉取 + 立即同步是兜底。
    func start875A() {
        let obs = ICSync875AObserver.shared
        guard !obs.started875 else { return }
        obs.started875 = true
        PodcastStore.shared.objectWillChange
            .sink { [weak self] _ in self?.schedulePush874() }.store(in: &obs.cancellables875)
        RadioStore.shared.objectWillChange
            .sink { [weak self] _ in self?.schedulePush874() }.store(in: &obs.cancellables875)
        // MusicResume 只在换集/标记/清除这类可见变化时 notify（播放中 5 秒静默保存不发），
        // 暂停/听完的保存会发；纯静默进度靠进前台与下一次可见变化带出去。
        MusicResume.shared.objectWillChange
            .sink { [weak self] _ in self?.schedulePush874() }.store(in: &obs.cancellables875)
        MusicResume.podcasts.objectWillChange
            .sink { [weak self] _ in self?.schedulePush874() }.store(in: &obs.cancellables875)
    }

    // MARK: 播客 + 电台域
    // 键：podshow|<feedKey>、radiosub|<normalizedURL>、radiostation|<normalizedURL>、
    // radiofav|<normalizedURL>、radiorecent|<normalizedURL>（+ __cleared875__ 清除水位）。
    // 退订/删台/删订阅/取消收藏靠条目消失打墓碑（已知比对）；清空最近另有水位条目，
    // 首次同步前清的也不会被别台旧记录复活。节目级收藏在 show.favorite 里随订阅走。

    func syncPodcastRadio875(_ root: URL) async throws -> (pending: Bool, others: [ICOtherDevice874]) {
        let pod = PodcastStore.shared
        let radio = RadioStore.shared
        let clearedKey875 = "radiorecent|__cleared875__"
        var current: [String: ICPodRadioValue875] = [:]
        var times: [String: Date] = [:]

        // 各机本地 UUID/seq 不进同步值：进了的话两边值永远不等，每轮同步互相
        // 重打时间、整条翻来覆去。应用时新条目在本机现生成 id（对齐靠 feedKey/URL）。
        let zeroID875 = UUID(uuidString: "00000000-0000-0000-0000-000000000000")!
        for s in pod.shows {
            var synced = s
            synced.id = zeroID875
            synced.episodes = []        // 单集缓存不进同步，别台订阅后本机重拉
            synced.checked = nil        // 本机检查状态不进同步（进了会误复活/误报失败）
            synced.failed = nil
            synced.updated = nil        // feed 更新时间随刷新变，进了会整条重打时间压别台用户字段
            synced.via = nil            // 来源/原始链接是各机 provenance，不同写法会让整条每轮翻
            synced.link = nil
            current["podshow|" + PodcastStore.feedKey(s.feed)] = .init(show: synced)
        }
        for sub in radio.subs {
            var synced = sub
            synced.id = zeroID875
            synced.updated = nil
            current["radiosub|" + RadioStore.normalizedURL(sub.url)] = .init(sub: synced)
        }
        for st in radio.stations where st.subId == nil {
            var synced = st
            synced.id = zeroID875
            synced.seq = nil            // 加入顺序各机不同，进了同样每轮翻
            current["radiostation|" + RadioStore.normalizedURL(st.url)] = .init(station: synced)
        }
        let stationByID = Dictionary(radio.stations.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
        for (i, id) in radio.favs.enumerated() {
            guard let st = stationByID[id] else { continue }
            current["radiofav|" + RadioStore.normalizedURL(st.url)] = .init(order: i)
        }
        for (i, id) in radio.recents.enumerated() {
            guard let st = stationByID[id] else { continue }
            let key = "radiorecent|" + RadioStore.normalizedURL(st.url)
            let at = radio.recentAt[id.uuidString]
            current[key] = .init(order: i, at: at)
            if let at { times[key] = at }   // LWW 按真实收听时间，不按同步时间
        }
        if let cleared = radio.recentsClearedAt875 {
            current[clearedKey875] = .init(at: cleared)
            times[clearedKey875] = cleared
        }

        // 本机暂时表示不了的已知收藏/最近（台还没随订阅刷新出来）带回 current，
        // 不然已知比对会把它们误打墓碑。台在本地而不在收藏/最近里 = 真取消，照常墓碑。
        let known = knownEntries874(.podcastRadio, as: ICPodRadioValue875.self)
        let localStationKeys = Set(radio.stations.map { RadioStore.normalizedURL($0.url) })
        var carry875A: Set<String> = []
        for (k, e) in known where !e.deleted && current[k] == nil {
            guard let v = e.value else { continue }
            if k == clearedKey875 {
                current[k] = v   // 清除水位只进不退，本机没记过也带着走
            } else if k.hasPrefix("radiofav|") {
                if !localStationKeys.contains(String(k.dropFirst(9))) { carry875A.insert(k) }
            } else if k.hasPrefix("radiorecent|") {
                if !localStationKeys.contains(String(k.dropFirst(12))) { carry875A.insert(k) }
            } else if !manualSync874 {
                // C7 整类空表防护：播客/电台订阅/自加台整类为空疑似读失败
                if k.hasPrefix("podshow|"), pod.shows.isEmpty { carry875A.insert(k) }
                if k.hasPrefix("radiosub|"), radio.subs.isEmpty { carry875A.insert(k) }
                if k.hasPrefix("radiostation|"),
                   radio.stations.allSatisfy({ $0.subId != nil }) { carry875A.insert(k) }
            }
        }
        if !carry875A.isEmpty { pendingAlign874 += carry875A.count }
        if !manualSync874, (pod.shows.isEmpty || radio.subs.isEmpty),
           known.keys.contains(where: { $0.hasPrefix("podshow|") || $0.hasPrefix("radiosub|") }) {
            blockedDomains874.insert(ICSyncDomain874.podcastRadio.rawValue)
        }

        let r = await mergeDomain874(.podcastRadio, root: root, current: current,
                                     currentTimes: times,
                                     orderOnly: { $0.show == $1.show && $0.station == $1.station
                                         && $0.sub == $1.sub && $0.at == $1.at },
                                     carry: carry875A)
        var merged = r.merged
        // 清除水位之前的最近记录一律墓碑（别台还没同步到清除、旧记录后到也不复活）
        if let marker = merged[clearedKey875], !marker.deleted, let clearedAt = marker.value?.at {
            for (k, e) in merged where k != clearedKey875 && k.hasPrefix("radiorecent|") && !e.deleted {
                let playedAt = e.value?.at ?? e.updatedAt
                guard playedAt <= clearedAt else { continue }
                // 墓碑时间要压过对方条目时间才能收敛（对方条目可能是清除后才同步过来的）
                let stamp = max(clearedAt, e.updatedAt.addingTimeInterval(0.001))
                merged[k] = ICSyncEntry874(updatedAt: stamp, deleted: true, value: nil)
            }
        }
        if !r.pending { applyPodcastRadio875(merged) }
        saveKnown874(.podcastRadio, merged)
        try await publish874(.podcastRadio, root: root, entries: merged)
        return (r.pending, r.others)
    }

    private func applyPodcastRadio875(_ merged: [String: ICSyncEntry874<ICPodRadioValue875>]) {
        let pod = PodcastStore.shared
        let radio = RadioStore.shared
        func alive875A(_ prefix: String) -> [(String, ICPodRadioValue875)] {
            merged.compactMap { k, e in
                guard k.hasPrefix(prefix), !e.deleted, let v = e.value else { return nil }
                return (String(k.dropFirst(prefix.count)), v)
            }
        }

        // 播客：feedKey 对齐。已有节目保留本机 id/单集缓存/检查状态，只换元信息+用户字段
        // （换 id 会让本地 pod:<id>:<guid> 进度成孤儿）；新节目整条收下，单集随后本机重拉。
        var nextShows: [PodcastShow] = []
        var newShowIDs: [UUID] = []
        for (_, v) in alive875A("podshow|") {
            guard let synced = v.show else { continue }
            let key = PodcastStore.feedKey(synced.feed)
            if let mine = pod.shows.first(where: { PodcastStore.feedKey($0.feed) == key }) {
                var m = mine
                m.feed = synced.feed    // 同 feedKey 的写法差异收养胜方，不然整条每轮翻
                m.title = synced.title
                m.author = synced.author
                m.artwork = synced.artwork
                m.summary = synced.summary
                m.genre = synced.genre
                m.website = synced.website
                m.favorite = synced.favorite
                m.category = synced.category
                m.note = synced.note
                m.autoUpdate = synced.autoUpdate
                m.hidden = synced.hidden
                m.appleId = synced.appleId   // via/link 本机 provenance，不覆盖
                m.added = synced.added
                nextShows.append(m)
            } else {
                var s = synced
                s.id = UUID()           // 同步值里的 id 已归一化，本机现生成
                s.episodes = []
                nextShows.append(s)
                newShowIDs.append(s.id)
            }
        }
        // 本地顺序本就是加入时间倒序（add 插队首），同步后按 added 倒序近似还原
        nextShows.sort { ($0.added ?? .distantPast) > ($1.added ?? .distantPast) }

        // 电台订阅：normalizedURL 对齐，保留本机 id/刷新时间；新订阅随后本机重拉台列表
        var nextSubs: [RadioSub] = []
        var newSubIDs: [UUID] = []
        for (_, v) in alive875A("radiosub|") {
            guard let synced = v.sub else { continue }
            let key = RadioStore.normalizedURL(synced.url)
            if let mine = radio.subs.first(where: { RadioStore.normalizedURL($0.url) == key }) {
                var m = mine
                m.url = synced.url      // 同 normalizedURL 的写法差异收养胜方
                m.name = synced.name
                nextSubs.append(m)
            } else {
                var s = synced
                s.id = UUID()
                nextSubs.append(s)
                newSubIDs.append(s.id)
            }
        }

        // 电台台表：从本地表出发增删改，订阅派生台的位置/存续随订阅走。
        // 被删订阅的台：收藏过的脱离订阅保留（同 removeSub 口径），没收藏的跟着删。
        let nextSubIDs = Set(nextSubs.map(\.id))
        let favIDSet = Set(radio.favs)
        var nextStations: [RadioStation] = radio.stations.compactMap { st in
            guard let sid = st.subId, !nextSubIDs.contains(sid) else { return st }
            guard favIDSet.contains(st.id) else { return nil }
            var m = st
            m.subId = nil
            return m
        }
        let aliveManual = alive875A("radiostation|").compactMap { $0.1.station }
            .sorted { $0.name.localizedStandardCompare($1.name) == .orderedAscending }
        let aliveManualKeys = Set(aliveManual.map { RadioStore.normalizedURL($0.url) })
        nextStations.removeAll {
            $0.subId == nil && !aliveManualKeys.contains(RadioStore.normalizedURL($0.url))
        }
        for synced in aliveManual {
            let key = RadioStore.normalizedURL(synced.url)
            if let i = nextStations.firstIndex(where: {
                $0.subId == nil && RadioStore.normalizedURL($0.url) == key
            }) {
                var m = nextStations[i]
                m.url = synced.url      // 同 normalizedURL 的写法差异收养胜方
                m.name = synced.name
                m.logo = synced.logo
                m.group = synced.group
                m.color = synced.color
                nextStations[i] = m   // 保留本机 id/seq
            } else if nextStations.contains(where: { RadioStore.normalizedURL($0.url) == key }) {
                continue   // 本机是订阅派生台，不再叠一份手动台；收藏/最近对齐到它
            } else {
                var s = synced
                s.id = UUID()
                s.subId = nil
                s.seq = (nextStations.compactMap(\.seq).max() ?? -1) + 1
                nextStations.append(s)
            }
        }

        // 收藏/最近：normalizedURL 对齐台表；对不上的留在 known 里下轮再对（不丢、不误墓碑）
        func stationID875(_ urlKey: String) -> UUID? {
            nextStations.first { RadioStore.normalizedURL($0.url) == urlKey }?.id
        }
        let favPairs = alive875A("radiofav|").sorted { ($0.1.order ?? 999) < ($1.1.order ?? 999) }
        let nextFavs = favPairs.compactMap { stationID875($0.0) }
        let recentPairs = alive875A("radiorecent|")
            .filter { $0.0 != "__cleared875__" }
            .sorted { ($0.1.order ?? 999) < ($1.1.order ?? 999) }
        var nextRecents: [UUID] = []
        var nextRecentAt: [String: Date] = [:]
        for (urlKey, v) in recentPairs {
            guard let id = stationID875(urlKey), !nextRecents.contains(id) else { continue }
            nextRecents.append(id)
            if let at = v.at { nextRecentAt[id.uuidString] = at }
        }
        var clearedAt = radio.recentsClearedAt875
        if let marker = merged["radiorecent|__cleared875__"], !marker.deleted,
           let at = marker.value?.at, at > (clearedAt ?? .distantPast) {
            clearedAt = at
        }

        applying874 = true
        pod.applySync875(shows: nextShows)
        radio.applySync875(stations: nextStations, subs: nextSubs, favs: nextFavs,
                           recents: Array(nextRecents.prefix(24)), recentAt: nextRecentAt,
                           recentsClearedAt875: clearedAt)
        applying874 = false

        // 新订阅本机重拉（播客单集/电台台列表）；失败留空表，用户手动刷新可补
        for id in newShowIDs {
            Task { try? await PodcastStore.shared.refresh(id) }
        }
        for id in newSubIDs {
            Task { _ = try? await RadioStore.shared.refresh(id) }
        }
    }

    // MARK: 有声书 + 播客进度（并入 progress 域，核心 syncProgress874 调用）
    // 键：有声书 abook|<网盘身份>|<file id>（复用 874 身份口径）；
    // 本机源（Documents/有声书等）无身份，用伪身份 abook|local|<相对路径>，
    // 同一相对路径在各机认同一章。无身份的其它源（Emby/Jellyfin/夸克/光鸭/分享）不进同步。
    // 播客 pod:<feedKey>:<episode guid>（本地键 pod:<showUUID>:<guid>，UUID 各机不同，
    // 换成 feedKey 才跨机认同一节目）。值复用 ICProgValue874（ms/total），
    // 条目时间 = MusicResume.Entry.at；清除走 cleared875 墓碑（真实清除时间）。

    func abookOutKey875(_ id: String, _ maps: (toId: [String: String], toLocal: [String: UUID])) -> String? {
        guard id.count > 37, id[id.index(id.startIndex, offsetBy: 36)] == ":",
              let uuid = UUID(uuidString: String(id.prefix(36))) else { return nil }
        if let identity = maps.toId[uuid.uuidString] {
            return "abook|" + identity + "|" + id.dropFirst(37)
        }
        guard SourceStore.shared.source(uuid)?.kind == .local else { return nil }
        return "abook|local|" + id.dropFirst(37)
    }

    func abookInKey875(_ key: String, _ maps: (toId: [String: String], toLocal: [String: UUID])) -> String? {
        guard key.hasPrefix("abook|") else { return nil }
        let rest = String(key.dropFirst(6))
        if rest.hasPrefix("local|") {
            guard let local = SourceStore.shared.sources.first(where: { $0.kind == .local })
            else { return nil }
            return local.id.uuidString + ":" + rest.dropFirst(6)
        }
        return inKey874(rest, maps.toLocal)
    }

    func podOutKey875(_ id: String, _ showsByID: [UUID: PodcastShow]) -> String? {
        guard id.hasPrefix("pod:"), id.count > 41,
              let uuid = UUID(uuidString: String(id.dropFirst(4).prefix(36))),
              let show = showsByID[uuid] else { return nil }
        let guid = id.dropFirst(41)   // "pod:" + 36 位 UUID + ":"
        guard !guid.isEmpty else { return nil }
        return "pod:" + PodcastStore.feedKey(show.feed) + ":" + guid
    }

    func podInKey875(_ key: String) -> String? {
        guard key.hasPrefix("pod:") else { return nil }
        let rest = String(key.dropFirst(4))
        // feedKey 本身可能含冒号（端口），按已知节目逐个比前缀，取最长的那个
        var best: (show: PodcastShow, guid: String)?
        for show in PodcastStore.shared.shows {
            let prefix = PodcastStore.feedKey(show.feed) + ":"
            guard rest.hasPrefix(prefix) else { continue }
            let guid = String(rest.dropFirst(prefix.count))
            if !guid.isEmpty, guid.count < (best?.guid.count ?? Int.max) {
                best = (show, guid)
            }
        }
        guard let best else { return nil }
        return "pod:" + best.show.id.uuidString + ":" + best.guid
    }

    /// 收集有声书+播客的本地进度条目与清除墓碑（核心并进 progress 域 current 后统一合并）
    func progressExtra875(_ maps: (toId: [String: String], toLocal: [String: UUID]))
        -> (current: [String: ICProgValue874], times: [String: Date], cleared: [(String, Date)]) {
        var current: [String: ICProgValue874] = [:]
        var times: [String: Date] = [:]
        var cleared: [(String, Date)] = []
        func ms875(_ sec: Double) -> Int {   // 防非有限/异常大值 Int 转换溢出
            guard sec.isFinite else { return 0 }
            return Int(min(max(sec, 0), 7 * 86400) * 1000)
        }

        let books = MusicResume.shared
        for (id, e) in books.items where !MusicResume.isPod(id) {
            guard let key = abookOutKey875(id, maps) else { continue }
            current[key] = .init(ms: ms875(e.pos), total: ms875(e.dur))
            times[key] = e.at
        }
        for (id, at) in books.cleared875 where !MusicResume.isPod(id) {
            if let key = abookOutKey875(id, maps) { cleared.append((key, at)) }
        }

        let showsByID = Dictionary(PodcastStore.shared.shows.map { ($0.id, $0) },
                                    uniquingKeysWith: { a, _ in a })
        let pods = MusicResume.podcasts
        for (id, e) in pods.items {
            guard let key = podOutKey875(id, showsByID) else { continue }
            current[key] = .init(ms: ms875(e.pos), total: ms875(e.dur))
            times[key] = e.at
        }
        for (id, at) in pods.cleared875 {
            if let key = podOutKey875(id, showsByID) { cleared.append((key, at)) }
        }
        return (current, times, cleared)
    }

    /// 合并结果里的有声书/播客条目写回 MusicResume（LWW 过滤在 applySync875 内；
    /// 调用方已包 applying874）。本机认不出的条目跳过，留在 known 里下轮再对。
    func applyProgressExtra875(_ merged: [String: ICSyncEntry874<ICProgValue874>],
                               _ maps: (toId: [String: String], toLocal: [String: UUID])) {
        typealias Change875 = (id: String, entry: MusicResume.Entry?, at: Date, albumKey: String?)
        var bookChanges: [Change875] = []
        var podChanges: [Change875] = []
        let bookAlbumKeys = Dictionary(MusicStore.books.tracks.map { ($0.id, $0.albumKey) },
                                       uniquingKeysWith: { a, _ in a })
        for (k, e) in merged {
            let entry: MusicResume.Entry?
            if e.deleted {
                entry = nil
            } else if let v = e.value {
                entry = .init(pos: Double(v.ms) / 1000, dur: Double(v.total) / 1000, at: e.updatedAt)
            } else {
                continue
            }
            if k.hasPrefix("abook|") {
                guard let localID = abookInKey875(k, maps) else { continue }
                bookChanges.append((localID, entry, e.updatedAt, bookAlbumKeys[localID]))
            } else if k.hasPrefix("pod:") {
                guard let localID = podInKey875(k) else { continue }
                var albumKey: String?
                if let uuid = UUID(uuidString: String(localID.dropFirst(4).prefix(36))),
                   let show = PodcastStore.shared.show(uuid) {
                    // 与 PodcastStore.track 的 legacyAlbumKey 同口径（artist\u{1}album 小写）
                    let artist = show.author.isEmpty ? show.title : show.author
                    albumKey = (artist + "\u{1}" + show.title).lowercased()
                }
                podChanges.append((localID, entry, e.updatedAt, albumKey))
            }
        }
        if !bookChanges.isEmpty { MusicResume.shared.applySync875(bookChanges) }
        if !podChanges.isEmpty { MusicResume.podcasts.applySync875(podChanges) }
    }
}
