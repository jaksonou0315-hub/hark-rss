import SwiftUI

// MARK: - 1.23.48 文件夹类型（用户 2026-12-07 同意的方案）
// 收藏的文件夹星标旁有类型胶囊：影视类型（自动识别 / 电影 / 动画电影 / 电视剧 / 动画 / 综艺 / 纪录片 / 演唱会 / 短剧）
// ＋ 归属（无 / BL / 迪斯尼等品牌，可叠加）；或者音频类型（音乐 / 有声书 / 播客 / 环境音，走音乐库）。
// 规则按「来源 + 名字路径」存（和 LibraryFile.meta["dirPath"]、FolderFavorites.coverPath 同一套路径），子文件夹继承，可单独改。
// 优先级：单片手动「移到分类」> 文件夹规则 > 自动判断。指定电影 / 剧集时刮削只搜对应类型。

enum FolderVideoType: String, CaseIterable, Identifiable {
    case movie, animeMovie, tv, anime, variety, doc, concert, short
    var id: String { rawValue }
    var name: String {
        switch self {
        case .movie: "电影"; case .animeMovie: "动画电影"; case .tv: "电视剧"; case .anime: "动画"
        case .variety: "综艺"; case .doc: "纪录片"; case .concert: "演唱会"; case .short: "短剧"
        }
    }
    var icon: String {
        switch self {
        case .movie: "film"; case .animeMovie: "sparkles.tv"; case .tv: "tv"; case .anime: "sparkles"
        case .variety: "music.mic"; case .doc: "globe.asia.australia"; case .concert: "music.note"; case .short: "iphone"
        }
    }
    var category: Groupings.Category {
        switch self {
        case .movie: .movie; case .animeMovie: .animeMovie; case .tv: .tv; case .anime: .anime
        case .variety: .variety; case .doc: .doc; case .concert: .concert; case .short: .shortDrama
        }
    }
    /// 刮削时搜剧集还是电影；纪录片两种都有，不强制
    var forcedTV: Bool? {
        switch self {
        case .movie, .animeMovie, .concert: false
        case .tv, .anime, .variety, .short: true
        case .doc: nil
        }
    }
}

struct FolderRule: Hashable {
    var type: FolderVideoType?
    /// 归属：.bl 或品牌（Studio.brands 的 category）
    var brand: Groupings.Category?
    var isEmpty: Bool { type == nil && brand == nil }
    var raw: String { (type?.rawValue ?? "") + "|" + (brand?.rawValue ?? "") }
    init(type: FolderVideoType? = nil, brand: Groupings.Category? = nil) { self.type = type; self.brand = brand }
    init?(raw: String) {
        let p = raw.split(separator: "|", omittingEmptySubsequences: false).map(String.init)
        guard p.count == 2 else { return nil }
        type = FolderVideoType(rawValue: p[0]); brand = Groupings.Category(rawValue: p[1])
        if isEmpty { return nil }
    }
    var label: String {
        switch (type, brand) {
        case (nil, nil): "自动识别"
        case (let t?, nil): t.name
        case (nil, let b?): b.name
        case (let t?, let b?): "\(b.name)·\(t.name)"
        }
    }
    var icon: String { type?.icon ?? brand?.icon ?? "wand.and.rays" }
}

enum FolderRules {
    private static let key = "lib.folderRules"
    private static let lock = NSLock()
    nonisolated(unsafe) private static var cache: [String: FolderRule]?

    /// 可选的归属：BL + 首页品牌（不含短剧，短剧是类型）
    static var brands: [Groupings.Category] { [.bl] + Groupings.Studio.brands.map(\.category) }

    private static func dict() -> [String: FolderRule] {
        lock.lock(); defer { lock.unlock() }
        if let c = cache { return c }
        let raw = (UserDefaults.standard.dictionary(forKey: key) as? [String: String]) ?? [:]
        var d: [String: FolderRule] = [:]
        for (k, v) in raw { if let r = FolderRule(raw: v) { d[k] = r } }
        cache = d; return d
    }
    private static func k(_ sid: UUID, _ path: String) -> String { sid.uuidString + ":" + path }

    /// 这个文件夹自己设的规则（不含继承）
    static func own(_ sid: UUID, _ path: String) -> FolderRule? { dict()[k(sid, path)] }
    /// 生效的规则：自己或最近的上级
    static func effective(_ sid: UUID, _ path: String) -> FolderRule? {
        let d = dict()
        guard !d.isEmpty, !path.isEmpty else { return nil }
        var p = path
        while !p.isEmpty {
            if let r = d[k(sid, p)] { return r }
            guard let i = p.lastIndex(of: "/"), i != p.startIndex else { break }
            p = String(p[..<i])
        }
        return nil
    }
    /// 一部片的规则：看它的文件所在文件夹
    static func rule(_ i: LibraryItem) -> FolderRule? {
        guard !dict().isEmpty else { return nil }
        for f in i.files.prefix(3) {
            if let dp = f.file.meta["dirPath"], let r = effective(f.sourceId, dp) { return r }
        }
        return nil
    }
    static func category(_ i: LibraryItem) -> Groupings.Category? {
        guard let r = rule(i) else { return nil }
        return r.brand ?? r.type?.category
    }
    static func forcedTV(_ i: LibraryItem) -> Bool? { rule(i)?.type?.forcedTV }
    /// 品牌页子分类（电影 / 动画电影 / 动画 / 电视剧）
    static func studioSub(_ i: LibraryItem) -> Groupings.DisneySub? {
        guard let t = rule(i)?.type else { return nil }
        switch t {
        case .movie, .concert: return .movie
        case .animeMovie: return .animeMovie
        case .anime: return .anime
        case .tv, .short: return .tv
        case .variety: return .variety          // 1.23.54
        case .doc: return i.isTV ? .doc : .movie
        }
    }
    static func blSub(_ i: LibraryItem) -> Groupings.BLSub? {
        guard let t = rule(i)?.type else { return nil }
        switch t {
        case .movie, .concert: return .movie
        case .animeMovie, .anime: return .anime
        case .tv: return .tv
        case .variety: return .variety
        case .short: return .short
        case .doc: return i.isTV ? .tv : .movie
        }
    }

    @MainActor static func set(_ sid: UUID, _ path: String, _ r: FolderRule?) {
        var raw = (UserDefaults.standard.dictionary(forKey: key) as? [String: String]) ?? [:]
        let before = effectiveTVs(sid, path)
        raw[k(sid, path)] = (r?.isEmpty ?? true) ? nil : r!.raw
        UserDefaults.standard.set(raw, forKey: key)
        lock.lock(); cache = nil; lock.unlock()
        Groupings.invalidateCaches()
        MenuGate.post(.categoryChanged)
        // 电影 ⇄ 剧集变了：把类型对不上的片重新匹配（不碰 115，免得风控）
        if before != r?.type?.forcedTV { Task { await rematch(sid, path) } }
    }
    private static func effectiveTVs(_ sid: UUID, _ path: String) -> Bool? { effective(sid, path)?.type?.forcedTV }

    @MainActor private static func rematch(_ sid: UUID, _ path: String) async {
        guard let src = SourceStore.shared.source(sid), src.kind != .pan115 else { return }
        let lib = LibraryStore.shared
        let hit = lib.items.filter { it in
            guard let want = forcedTV(it), want != it.isTV, Groupings.categoryOverride(it.id) == nil else { return false }
            return it.files.contains { f in
                guard f.sourceId == sid, let dp = f.file.meta["dirPath"] else { return false }
                return dp == path || dp.hasPrefix(path + "/")
            }
        }
        for it in hit.prefix(30) {
            await MenuGate.waitClosed()
            _ = await lib.rescanItem(it.id)
        }
    }
}

/// 收藏文件夹星标旁的类型胶囊 + 菜单
struct FolderTypeChip: View {
    let source: MediaSource
    let dir: RemoteFile
    /// 名字路径（FolderFavorites.coverPath）；nil = 不在影视收藏里
    let path: String?
    var compact = false
    var onPicked: (String, Int) -> Void     // 提示文字，所属的文件源分段（0 影视 / 1 音乐 / 2 阅读）
    @ObservedObject private var favs = FolderFavorites.shared
    @ObservedObject private var music = MusicStore.shared
    @ObservedObject private var reading = ReadingStore.shared     // 1.23.189 漫画 / 电子书

    var body: some View {
        let mk = music.folderKind(source, dir)
        let rk = mk == nil ? reading.folderKind(source, dir) : nil
        let other = mk != nil || rk != nil
        let rule = path.flatMap { FolderRules.own(source.id, $0) }
        let inheritedRule = rule == nil ? path.flatMap { FolderRules.effective(source.id, $0) } : nil
        let title = mk?.title ?? rk?.title ?? (rule ?? inheritedRule)?.label ?? "自动识别"
        let icon = mk?.icon ?? rk?.icon ?? (rule ?? inheritedRule)?.icon ?? "wand.and.rays"
        LockedMenu {
            Section("影视类型") {
                Button { pickVideo(type: nil, keepBrand: true, rule: rule) } label: {
                    Label("自动识别", systemImage: !other && rule?.type == nil ? "checkmark" : "wand.and.rays")
                }
                ForEach(FolderVideoType.allCases) { t in
                    Button { pickVideo(type: t, keepBrand: true, rule: rule) } label: {
                        Label(t.name, systemImage: !other && rule?.type == t ? "checkmark" : t.icon)
                    }
                }
            }
            Section("音频（放进音乐库）") {
                ForEach(MusicKind.allCases) { k in
                    Button { pickAudio(k) } label: { Label(k.title, systemImage: mk == k ? "checkmark" : k.icon) }
                }
            }
            Section("阅读（放进阅读库）") {
                ForEach(ReadKind.allCases) { k in
                    Button { pickReading(k, rule: rule) } label: { Label(k.title, systemImage: rk == k ? "checkmark" : k.icon) }
                }
            }
            LockedMenu {
                Button { pickBrand(nil, rule: rule) } label: { Label("无", systemImage: rule?.brand == nil ? "checkmark" : "circle") }
                ForEach(FolderRules.brands, id: \.self) { b in
                    Button { pickBrand(b, rule: rule) } label: { Label(b.name, systemImage: rule?.brand == b ? "checkmark" : b.icon) }
                }
            } label: { Label("归属：\(rule?.brand?.name ?? "无")", systemImage: "tag") }
            .disabled(other)
        } label: {
            HStack(spacing: 3) {
                Image(systemName: icon).font(.system(size: 10, weight: .semibold))
                if !compact { Text(title).font(.caption2.weight(.medium)).lineLimit(1) }
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 7, weight: .bold))
            }
            .foregroundStyle(inheritedRule != nil && rule == nil && !other ? Color.secondary : Color.accentColor)
            .padding(.horizontal, 7).padding(.vertical, 4)
            .background(Capsule().fill(Color.accentColor.opacity(0.16)))
            .contentShape(Capsule())
        }
        .buttonStyle(.borderless)
        .accessibilityLabel("目录里的内容：\(title)")
    }

    /// 从音乐库挪回影视：移出音乐库，收藏到影视
    private func ensureVideo() -> String? {
        // 已在影视收藏里（自己收藏或继承上级）就直接用它的路径
        if !music.contains(source, dir), let p = favs.coverPath(source, dir) { return p }
        if let f = MusicStore.folder(source.id, dir) { music.removeFolder(f) }
        favs.setVideo(source, dir, on: true)
        return favs.coverPath(source, dir)
    }
    private func pickVideo(type: FolderVideoType?, keepBrand: Bool, rule: FolderRule?) {
        ReadingStore.shared.setFolderKind(source: source, dir: dir, kind: nil)     // 1.23.189 选影视类型 / 自动 = 移出阅读库
        guard let p = ensureVideo() else { return }
        let r = FolderRule(type: type, brand: keepBrand ? rule?.brand : nil)
        FolderRules.set(source.id, p, r)
        onPicked("「\(dir.name)」设为\(r.label)", 0)
    }
    private func pickBrand(_ b: Groupings.Category?, rule: FolderRule?) {
        ReadingStore.shared.setFolderKind(source: source, dir: dir, kind: nil)
        guard let p = ensureVideo() else { return }
        let r = FolderRule(type: rule?.type, brand: b)
        FolderRules.set(source.id, p, r)
        onPicked("「\(dir.name)」设为\(r.label)", 0)
    }
    private func pickAudio(_ k: MusicKind) {
        if let p = path { FolderRules.set(source.id, p, nil) }
        favs.setVideo(source, dir, on: false)
        ReadingStore.shared.setFolderKind(source: source, dir: dir, kind: nil)
        let msg = music.addFolder(source: source, dir: dir, kind: k)
        onPicked("「\(dir.name)」\(msg)", 1)
    }
    /// 1.23.190 设为 漫画 / 电子书：加进阅读库（ReadingStore.add 会把它移出影视收藏和音乐库），只在 文件源 › 阅读 出现，
    /// 影视扫描不再进这个文件夹。不跳转。
    private func pickReading(_ k: ReadKind, rule: FolderRule?) {
        if let p = path, rule != nil { FolderRules.set(source.id, p, nil) }
        let msg = ReadingStore.shared.setFolderKind(source: source, dir: dir, kind: k) ?? ""
        onPicked("「\(dir.name)」\(msg)", 2)
    }
}

/// 1.23.190 频道互斥：一个文件夹只属于 影视 / 音乐 / 阅读 其中一个
@MainActor
enum ReadChannel {
    /// 进阅读库之前：移出音乐库、移出影视收藏（直接收藏的取消；收藏里的子文件夹按「移除子文件夹」处理，片子从媒体库拿掉）
    static func leaveOthers(_ s: MediaSource, _ d: RemoteFile?) {
        guard let d, d.isDir else { return }      // 整盘 / 单个文件不动别的频道
        if let f = MusicStore.folder(s.id, d) { MusicStore.shared.removeFolder(f) }
        let favs = FolderFavorites.shared
        if favs.items.contains(where: { $0.sourceId == s.id && $0.dir?.id == d.id }) { favs.setVideo(s, d, on: false) }
        else if favs.coverPath(s, d) != nil { favs.removeSub(s, d) }
        // 直接「添加到媒体库」的影视文件夹（不在收藏里）也拿掉
        let lib = LibraryStore.shared
        for f in lib.folders where f.sourceId == s.id && f.dir.id == d.id { lib.removeFolder(f) }
    }
    /// 进影视 / 音乐之前：移出阅读库
    static func leaveReading(_ s: MediaSource, _ d: RemoteFile?) {
        guard let d, d.isDir, ReadDirs.contains(s.id, d.id) else { return }
        ReadingStore.shared.setFolderKind(source: s, dir: d, kind: nil)
    }
}

extension Notification.Name {
    /// object: Int 分段（0 影视 / 1 音乐 / 2 阅读）。文件源回到首页并切到这个分段
    static let showSourcesSection = Notification.Name("sources.showSection")
}
