import SwiftUI
import Observation

// MARK: - 825 全局文件夹类型（用户 FolderKind 代码落地）
// 与现有三库桥接：影视走 FolderRules（刮削 forcedTV/分类、子级继承），
// 音频走 MusicStore（音乐/有声书/播客/环境音），阅读走 ReadingStore（漫画/电子书），
// 三者互斥（ReadChannel）。本文件是统一入口与胶囊，不另建第二份归库真相。

enum FolderKind: String, Codable, CaseIterable, Identifiable {
    case auto
    case movie, animatedMovie, tvShow, anime, variety, documentary, concert, shortDrama
    case music, audiobook, podcast, ambient
    case comic, ebook

    var id: String { rawValue }
    var title: String {
        switch self {
        case .auto: "自动识别"
        case .movie: "电影"; case .animatedMovie: "动画电影"; case .tvShow: "电视剧"
        case .anime: "动画"; case .variety: "综艺"; case .documentary: "纪录片"
        case .concert: "演唱会"; case .shortDrama: "短剧"
        case .music: "音乐"; case .audiobook: "有声书"; case .podcast: "播客"; case .ambient: "环境音"
        case .comic: "漫画"; case .ebook: "电子书"
        }
    }
    var symbol: String {
        switch self {
        case .auto: "rays"
        case .movie: "film"; case .animatedMovie: "sparkles.tv"; case .tvShow: "tv"
        case .anime: "sparkles"; case .variety: "music.mic"
        case .documentary: "globe.asia.australia"; case .concert, .music: "music.note"
        case .shortDrama: "iphone"; case .audiobook: "book.closed"
        case .podcast: "antenna.radiowaves.left.and.right"; case .ambient: "leaf"
        case .comic: "text.book.closed"; case .ebook: "book.closed"
        }
    }
    enum Library { case video, audio, reading, undecided }
    var library: Library {
        switch self {
        case .auto: .undecided
        case .music, .audiobook, .podcast, .ambient: .audio
        case .comic, .ebook: .reading
        default: .video
        }
    }
    // C路Low 死代码删：video/screen/program/audio/reading 五组静态数组全工程无调用（分组真相在 FolderScope.sections）

    var videoType: FolderVideoType? {
        switch self {
        case .movie: .movie; case .animatedMovie: .animeMovie; case .tvShow: .tv
        case .anime: .anime; case .variety: .variety; case .documentary: .doc
        case .concert: .concert; case .shortDrama: .short
        default: nil
        }
    }
    var musicKind: MusicKind? { MusicKind(rawValue: rawValue) }
    var readKind: ReadKind? { ReadKind(rawValue: rawValue) }
    init(video t: FolderVideoType) {
        switch t {
        case .movie: self = .movie; case .animeMovie: self = .animatedMovie; case .tv: self = .tvShow
        case .anime: self = .anime; case .variety: self = .variety; case .doc: self = .documentary
        case .concert: self = .concert; case .short: self = .shortDrama
        }
    }
}

struct FolderRef: Hashable, Codable {
    let sourceID: String
    let path: String
    var key: String { sourceID + "|" + FolderRef.normalize(path) }
    static func normalize(_ p: String) -> String {
        var s = p.trimmingCharacters(in: .whitespaces)
        if !s.hasPrefix("/") { s = "/" + s }
        while s.count > 1 && s.hasSuffix("/") { s.removeLast() }
        return s
    }
}

struct FolderSetting: Codable, Equatable {
    var kind: FolderKind = .auto
    var owner: String? = nil
}

@MainActor
@Observable
final class FolderKindStore {
    static let shared = FolderKindStore()
    private(set) var settings: [String: FolderSetting] = [:]
    private let defaultsKey = "folderKindSettings.v1"
    // 924 影视扫描在后台线程也要查手动类型：线程安全镜像，随 init/write 同步
    private static let lock924 = NSLock()
    nonisolated(unsafe) private static var snapshot924: [String: FolderSetting] = [:]
    init() {
        if let data = UserDefaults.standard.data(forKey: defaultsKey),
           let saved = try? JSONDecoder().decode([String: FolderSetting].self, from: data) {
            settings = saved
        }
        Self.lock924.lock(); Self.snapshot924 = settings; Self.lock924.unlock()
    }
    /// 924 生效类型（自己或最近上级的手动设置），任意线程可查；没设过为 .auto
    nonisolated static func effectiveKind924(sourceID: String, path: String) -> FolderKind {
        lock924.lock(); let snap = snapshot924; lock924.unlock()
        var p = FolderRef.normalize(path)
        while true {
            if let s = snap[FolderRef(sourceID: sourceID, path: p).key], s.kind != .auto { return s.kind }
            if p == "/" { return .auto }
            p = (p as NSString).deletingLastPathComponent
            if p.isEmpty { p = "/" }
        }
    }
    func explicit(_ f: FolderRef) -> FolderSetting { settings[f.key] ?? FolderSetting() }
    func effective(_ f: FolderRef) -> FolderSetting {
        var path = FolderRef.normalize(f.path)
        while true {
            if let s = settings[FolderRef(sourceID: f.sourceID, path: path).key], s.kind != .auto { return s }
            if path == "/" { return explicit(f) }
            path = (path as NSString).deletingLastPathComponent
            if path.isEmpty { path = "/" }
        }
    }
    func isInherited(_ f: FolderRef) -> Bool { explicit(f).kind == .auto && effective(f).kind != .auto }
    func setKind(_ kind: FolderKind, for f: FolderRef) {
        var s = explicit(f); s.kind = kind; write(s, f)
        NotificationCenter.default.post(name: .folderKindChanged, object: f)
    }
    func setOwner(_ owner: String?, for f: FolderRef) {
        var s = explicit(f); s.owner = owner; write(s, f)
    }
    private func write(_ s: FolderSetting, _ f: FolderRef) {
        settings[f.key] = (s == FolderSetting()) ? nil : s
        Self.lock924.lock(); Self.snapshot924 = settings; Self.lock924.unlock()   // 924
        if let data = try? JSONEncoder().encode(settings) {
            UserDefaults.standard.set(data, forKey: defaultsKey)
        }
    }
}

extension Notification.Name {
    static let folderKindChanged = Notification.Name("folderKindChanged")
}

// 827 分区
enum FolderScope: String, CaseIterable, Hashable {
    case video, music, reading
    var sections: [(title: String, kinds: [FolderKind])] {
        // 923 胶囊跨库可选：以前影视行只能选影视类型，漫画/小说误落影视后手动也改不去阅读。
        // 当前分区排第一，其余库跟在后面（自动识别只出现一次）；pick825 本就支持三库互迁。
        switch self {
        case .video: [("影视", [.auto, .movie, .tvShow, .animatedMovie, .anime, .shortDrama]), ("节目", [.variety, .documentary, .concert]),
                      ("音频", [.music, .audiobook, .podcast, .ambient]), ("阅读", [.comic, .ebook])]
        case .music: [("音频", [.auto, .music, .audiobook, .podcast, .ambient]),
                      ("阅读", [.comic, .ebook]),
                      ("影视", [.movie, .tvShow, .animatedMovie, .anime, .shortDrama]), ("节目", [.variety, .documentary, .concert])]
        case .reading: [("阅读", [.auto, .comic, .ebook]),
                        ("音频", [.music, .audiobook, .podcast, .ambient]),
                        ("影视", [.movie, .tvShow, .animatedMovie, .anime, .shortDrama]), ("节目", [.variety, .documentary, .concert])]
        }
    }
    var allKinds: [FolderKind] { sections.flatMap(\.kinds) }
}

// MARK: - 胶囊（各分区文件夹行共用；字号锁定固定 13/12/9）

struct FolderKindPill: View {
    let folder: FolderRef
    let scope: FolderScope
    var title: String = ""
    var owners: [String] = []
    /// 桥接现有三库所需（行内传入）；nil 时只存全局设置
    var source: MediaSource? = nil
    var dir: RemoteFile? = nil
    var compact = false
    var onPicked: ((String, Int) -> Void)? = nil
    @State private var store = FolderKindStore.shared
    @ObservedObject private var favs = FolderFavorites.shared
    @ObservedObject private var music = MusicStore.shared
    @ObservedObject private var reading = ReadingStore.shared
    @State private var showSheet826 = false
    @State private var sheetHeight827: CGFloat = 420
    @Environment(\.verticalSizeClass) private var vSize827

    private var legacyKind: FolderKind? {
        guard let source else { return nil }
        if let mk = music.folderKind(source, dir) { return FolderKind(rawValue: mk.rawValue) }
        if let rk = reading.folderKind(source, dir) { return FolderKind(rawValue: rk.rawValue) }
        if let t = FolderRules.own(source.id, folder.path)?.type { return FolderKind(video: t) }
        return nil
    }
    private var inheritedKind: FolderKind? {
        if store.isInherited(folder) { return store.effective(folder).kind }
        guard let source, legacyKind == nil,
              let t = FolderRules.effective(source.id, folder.path)?.type else { return nil }
        return FolderKind(video: t)
    }
    private var ownerName: String? {
        store.explicit(folder).owner
            ?? source.flatMap { FolderRules.own($0.id, folder.path)?.brand?.name }
    }

    var body: some View {
        let explicitKind: FolderKind = store.explicit(folder).kind
        let current: FolderKind = explicitKind != .auto ? explicitKind : (legacyKind ?? .auto)
        let shown: FolderKind = current != .auto ? current : (inheritedKind ?? .auto)
        let inherited: Bool = current == .auto && inheritedKind != nil
        let other: Bool = shown.library == .audio || shown.library == .reading
        Button { showSheet826 = true } label: {
            HStack(spacing: 4) {
                Image(systemName: shown.symbol).font(.system(size: 12, weight: .semibold))
                if !compact {
                    Text(shown.title).font(.system(size: 13, weight: .medium)).lineLimit(1)
                }
                Image(systemName: "chevron.up.chevron.down").font(.system(size: 9, weight: .bold))
            }
            .foregroundStyle(.primary.opacity(inherited ? 0.62 : 0.85))   // C路Low 继承态小字对比
            .padding(.horizontal, 10)
            .frame(height: 28)
            .background(Capsule().fill(Color.primary.opacity(0.12)))
            .contentShape(Capsule())
            .hit44(8)   // C路Low 胶囊命中高扩到44，视觉28不变
        }
        .sheet(isPresented: $showSheet826) {
            FolderKindSheet(folder: folder, scope: scope, subtitle: title, owners: owners,
                            current: current, ownerName: ownerName, ownerDisabled: other,
                            onPick: { pick825($0) }, onPickOwner: { pickOwner825($0) },
                            onContentHeight827: { sheetHeight827 = $0 })   // C路827 量内容高，不量弹窗高防反馈环
                .presentationDetents([.height(min(sheetHeight827, vSize827 == .compact ? 320 : 640)), .large])   // C路827 横屏封顶防溢出，可上拉到 large
                .presentationDragIndicator(.visible)
                .presentationCornerRadius(38)
                .environment(\.colorScheme, .light)   // 849 钉浅底深字，深色页挂胶囊不深底黑字
                .preferredColorScheme(.light)
                .presentationBackground { Color.white.opacity(0.88) }
                .dynamicTypeSize(.large)
        }
        .buttonStyle(.borderless)
        .dynamicTypeSize(.large)
        .accessibilityLabel("目录里的内容：\(shown.title)")
    }

    @MainActor private func pick825(_ k: FolderKind) {
        // 926 「自动识别」原强制迁影视再被 migrate 迁回循环删数据；改按名重新归类
        if k == .auto, let dir {
            if let mk = FolderFavorites.musicKind(dir.name) { pick825(FolderKind(rawValue: mk.rawValue) ?? .music); return }
            if let rk = FolderFavorites.readKind923(dir.name) { pick825(FolderKind(rawValue: rk.rawValue) ?? .comic); return }
        }
        store.setKind(k, for: folder)
        if let source, let dir { FolderFavorites.setManualVideo926(source.id, dir.id, k.library == .video || k == .auto) }   // 926 显式影视标记
        guard let source else { onPicked?("设为\(k.title)", 0); return }
        switch k.library {
        case .video, .undecided:
            ReadingStore.shared.setFolderKind(source: source, dir: dir, kind: nil)
            guard let p = ensureVideo(source) else { return }
            let brand = FolderRules.brands.first { $0.name == ownerName }
            let r = FolderRule(type: k.videoType, brand: brand)
            FolderRules.set(source.id, p, r)
            onPicked?("「\(dir?.name ?? source.name)」设为\(r.label)", 0)
        case .audio:
            guard let mk = k.musicKind else { return }
            FolderRules.set(source.id, folder.path, nil)
            if let dir { favs.setVideo(source, dir, on: false) }
            ReadingStore.shared.setFolderKind(source: source, dir: dir, kind: nil)
            let msg = music.addFolder(source: source, dir: dir, kind: mk)
            onPicked?("「\(dir?.name ?? source.name)」\(msg)", 1)
        case .reading:
            guard let rk = k.readKind else { return }
            // C路825 互斥补口：设阅读类型须同时移出影视收藏与音乐库（原只清 FolderRules，
            // 文件夹同时留在影视/音乐库里，三库互斥被破）；与 audio 分支同口径。
            FolderRules.set(source.id, folder.path, nil)
            if let dir { favs.setVideo(source, dir, on: false) }
            if let f = MusicStore.folder(source.id, dir) { music.removeFolder(f) }
            let msg = ReadingStore.shared.setFolderKind(source: source, dir: dir, kind: rk) ?? ""
            onPicked?("「\(dir?.name ?? source.name)」\(msg)", 2)
        }
    }

    @MainActor private func pickOwner825(_ o: String?) {
        store.setOwner(o, for: folder)
        guard let source else { return }
        ReadingStore.shared.setFolderKind(source: source, dir: dir, kind: nil)
        guard let p = ensureVideo(source) else { return }
        let type = FolderRules.own(source.id, p)?.type ?? store.explicit(folder).kind.videoType
        let r = FolderRule(type: type, brand: FolderRules.brands.first { $0.name == o })
        FolderRules.set(source.id, p, r)
        onPicked?("「\(dir?.name ?? source.name)」设为\(r.label)", 0)
    }

    @MainActor private func ensureVideo(_ source: MediaSource) -> String? {
        if !music.contains(source, dir), let p = favs.coverPath(source, dir) { return p }
        if let f = MusicStore.folder(source.id, dir) { music.removeFolder(f) }
        guard let dir else { return folder.path }
        favs.setVideo(source, dir, on: true)
        return favs.coverPath(source, dir)
    }
}


// MARK: - 826 底部弹窗版（用户 FolderKindSheet；选型走 825 桥接 pick825）
struct FolderKindSheet: View {
    let folder: FolderRef
    let scope: FolderScope
    var subtitle: String = ""
    var owners: [String] = []
    var current: FolderKind = .auto
    var ownerName: String? = nil
    var ownerDisabled = false
    var onPick: (FolderKind) -> Void = { _ in }
    var onPickOwner: (String?) -> Void = { _ in }
    var onContentHeight827: (CGFloat) -> Void = { _ in }
    @Environment(\.dismiss) private var dismiss
    private let cols = Array(repeating: GridItem(.flexible(), spacing: 8), count: 3)

    var body: some View {
        // C路827 内容可滚：横屏矮屏时弹窗封顶后下半部分（归属行）滚得到，不溢出屏外
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                HStack(spacing: 14) {
                    Button("取消") { dismiss() }
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 18)
                        .frame(height: 44)
                        .background(Capsule().fill(Color.primary.opacity(0.06)))
                        .buttonStyle(.plain)
                    VStack(alignment: .leading, spacing: 2) {
                        Text("文件夹类型（当前：\(current.title)）")
                            .font(.system(size: 17, weight: .bold))
                            .lineLimit(1).minimumScaleFactor(0.8)
                        if !subtitle.isEmpty {
                            Text("\(subtitle) · 子文件夹跟随")
                                .font(.system(size: 12))
                                .foregroundStyle(.secondary)
                        }
                    }
                    Spacer(minLength: 0)
                }
                .padding(.bottom, 6)
                ForEach(scope.sections, id: \.title) { sec in
                    let extra: [FolderKind] = (sec.title == scope.sections.first?.title && !scope.allKinds.contains(current)) ? [current] : []
                    section826(sec.title, sec.kinds + extra)
                }
                if !owners.isEmpty {
                    Menu {
                        Button("无") { onPickOwner(nil) }
                        ForEach(owners, id: \.self) { o in Button(o) { onPickOwner(o) } }
                    } label: {
                        HStack {
                            Image(systemName: "tag")
                            Text("归属")
                            Spacer()
                            Text(ownerName ?? "无").foregroundStyle(.secondary)
                            Image(systemName: "chevron.right")
                                .font(.system(size: 12, weight: .semibold))
                                .foregroundStyle(.secondary)
                        }
                        .font(.system(size: 15))
                        .foregroundStyle(.primary)
                        .padding(.horizontal, 16)
                        .frame(height: 50)
                        .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                            .fill(Color.primary.opacity(0.05)))
                    }
                    .padding(.top, 18)
                    .disabled(ownerDisabled)
                    .opacity(ownerDisabled ? 0.4 : 1)
                }
            }
            .padding(.horizontal, 20)
            .padding(.top, 20)
            .padding(.bottom, 24)
            .fixedSize(horizontal: false, vertical: true)
            .onGeometryChange(for: CGFloat.self) { $0.size.height } action: { onContentHeight827($0) }
        }
        .scrollBounceBehavior(.basedOnSize)
        .dynamicTypeSize(.large)
    }

    @ViewBuilder
    private func section826(_ title: String, _ kinds: [FolderKind]) -> some View {
        Text(title)
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.secondary)
            .padding(.horizontal, 4)
            .padding(.top, 14)
            .padding(.bottom, 8)
        LazyVGrid(columns: cols, spacing: 8) {
            ForEach(kinds) { k in
                KindTile826(kind: k, selected: k == current) {
                    onPick(k)
                    dismiss()
                }
            }
        }
    }
}

private struct KindTile826: View {
    let kind: FolderKind
    let selected: Bool
    let action: () -> Void
    var body: some View {
        Button(action: action) {
            VStack(spacing: 6) {
                Image(systemName: selected ? "checkmark" : kind.symbol)
                    .font(.system(size: 19, weight: .medium))
                    .frame(height: 22)
                Text(kind.title)
                    .font(.system(size: 14, weight: .medium))
                    .lineLimit(1)
            }
            .foregroundStyle(selected ? Color.white : Color.primary)
            .frame(maxWidth: .infinity)
            .frame(height: 62)
            .background(RoundedRectangle(cornerRadius: 16, style: .continuous)
                .fill(selected ? Color(white: 0.11) : Color.primary.opacity(0.05)))
            .contentShape(RoundedRectangle(cornerRadius: 16, style: .continuous))
        }
        .buttonStyle(.plain)
        .sensoryFeedback(.selection, trigger: selected)
    }
}
