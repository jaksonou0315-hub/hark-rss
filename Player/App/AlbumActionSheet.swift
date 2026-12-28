import SwiftUI

// MARK: - 807 专辑长按底部弹窗（用户 AlbumActionSheet.swift 原样数值）
// 依赖 787 MusicSheetStyle：musicSheetGlass（圆角 38+抓手）/ sheetGroupGlass（白 7.5%）/ SheetDivider（白 10% 左距 52）。
// 动作接现有真实功能；原 MusicAlbumMenu 多出的功能件（单曲专辑的收藏/下一首/队列/前往歌手、
// 全缓存删缓存、刮削中停止刮削、收藏页取消收藏专辑）条件保留，不丢。
// 专辑页 ⋯ 是独立的 MusicAlbumMoreSheet（549 一屏版，无播放/随机），不共用此 sheet，未动。

/// 935 专辑弹窗呈现仲裁：关弹窗后延迟执行的呈现类动作（编辑/刮削/
/// 换封面/前往歌手/删除确认/多选）统一 0.45 秒口径（原编辑类关后
/// 立刻执行抢呈现、删除/多选各延迟 0.45，口径不一致且会被系统吞）；
/// 带代次，期间用户长按打开另一张专辑弹窗则旧动作作废。弹窗刚关
/// 0.45 秒内长按另一张也延迟呈现，不与收起动画抢。
@MainActor
enum AlbumSheetGate935 {
    private static var gen935 = 0
    private static var pending935: Task<Void, Never>?
    private static var lastClose935 = Date.distantPast

    static func sheetOpened935() { cancelPending935() }
    static func sheetClosed935() { lastClose935 = Date() }
    static func cancelPending935() {
        gen935 += 1
        pending935?.cancel(); pending935 = nil
    }
    static func afterDismiss935(_ action: @escaping () -> Void) {
        gen935 += 1
        let gen = gen935
        pending935?.cancel()
        pending935 = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled, gen == gen935 else { return }
            pending935 = nil
            action()
        }
    }
    /// 距上次专辑弹窗关闭不足 0.45 秒时还要等多久才能开新的
    static func reopenWait935() -> Double {
        max(0, 0.45 - Date().timeIntervalSince(lastClose935))
    }
}

struct AlbumActionSheet: View {
    var album: MusicAlbum
    var onSelect: (() -> Void)? = nil
    /// 收藏页入口多出的「取消收藏专辑」
    var unfavorite807 = false
    /// 785 打开时所在页是否白页：编辑/刮削弹窗据此翻白底/海军蓝
    var white785 = false
    /// 550 前往歌手推入所在导航栈
    var stack807: String? = nil

    @Environment(\.dismiss) private var dismiss
    @ObservedObject private var user = MusicUserData.shared
    @ObservedObject private var offline = MusicOffline.shared
    @ObservedObject private var job = MusicScrapeJob.shared
    @ObservedObject private var regions = MusicRegions.shared
    @ObservedObject private var fav = FavoriteManager.shared
    @ObservedObject private var prefs = BookPrefs.shared
    @State private var radioCacheNote818 = false   // 818 电台直播流不能缓存，点缓存给提示不静默失败
    @State private var gateToken941: UUID?   // 935 MenuGate 配对（原专辑弹窗不锁）；941 持有者 token

    private var tracks: [MusicTrack] { album.tracks }
    private var isRadio: Bool { tracks.contains(where: RadioStore.isRadio) }
    private var single: MusicTrack? { tracks.count == 1 ? tracks.first : nil }
    private var allCached: Bool { !tracks.isEmpty && tracks.allSatisfy { offline.isCached($0) } }
    private var subtitle: String {
        [album.year.map(String.init), "\(tracks.count) 首"].compactMap { $0 }.joined(separator: " · ")
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(alignment: .leading, spacing: 0) {
                    header
                    quickActions.padding(.bottom, 18)

                    if !isRadio {
                        sectionTitle("标签与封面")
                        VStack(spacing: 0) {
                            row("pencil", "编辑专辑标签", presenting935: true) {
                                MusicEditCenter.shared.show(.album(album), white785: white785)
                            }
                            if let f = tracks.first, MusicStore.shared.kind(of: f) == .music {
                                SheetDivider()
                                navRow("circle.dashed", "修改分类") { categoryPicker807 }
                            }
                            SheetDivider()
                            if job.albumId == album.id {
                                row("stop.circle", "停止刮削", destructive: true) { job.cancel() }
                            } else if job.albumId != nil {
                                // 933 别专刮削中：不灰钮无解释，点按明说谁在刮
                                row("wand.and.stars", "刮削元数据（整张专辑）") {
                                    MusicToast851.shared.show("「\(job.albumTitle933)」正在刮削，完成后才能刮另一张", seconds: 3.5)
                                }
                                .opacity(0.55)
                            } else {
                                row("wand.and.stars", "刮削元数据（整张专辑）", presenting935: true) {
                                    MusicEditCenter.shared.show(.scrapeAlbum(album), white785: white785)
                                }
                            }
                            if let t = single {
                                SheetDivider()
                                row("magnifyingglass", "刮削单曲元数据（手动选）", presenting935: true) {
                                    MusicEditCenter.shared.show(.scrape(t), white785: white785)
                                }
                            } else if !tracks.isEmpty {
                                SheetDivider()
                                navRow("magnifyingglass", "刮削单曲元数据（手动选）") { trackScrapePicker807 }
                            }
                            SheetDivider()
                            row("photo", "更换封面（相册）", presenting935: true) { MusicEditCenter.shared.pickCover(album.id) }
                            SheetDivider()
                            row("globe", "在线找封面", presenting935: true) {
                                MusicEditCenter.shared.show(.onlineCover(album), white785: white785)
                            }
                            if !tracks.isEmpty {
                                SheetDivider()
                                row("tag", "重新读取标签") {
                                    let list = tracks
                                    let title = "「\(album.title)」"
                                    readTagsToast933(list, title: title)
                                }
                            }
                        }
                        .sheetGroupGlass()
                        .padding(.bottom, 18)
                    }

                    sectionTitle("管理")
                    VStack(spacing: 0) {
                        manageRows807
                    }
                    .sheetGroupGlass()
                }
                .padding(.horizontal, 16)
                .padding(.top, 20)
                .padding(.bottom, 24)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
            }
            .scrollIndicators(.hidden)
            .toolbar(.hidden, for: .navigationBar)
        }
        .presentationDetents([.medium, .large])
        .musicSheetGlass()
        .environment(\.colorScheme, .dark)
        .environment(\.isWhitePage758, false)   // 809 玻璃深底不随白页标记翻白
        .environment(\.isSheetGlass787, true)
        .tint(.white)   // 809 二级页返回/标题白字（白页黑 tint 继承进来会黑压玻璃）
        .preferredColorScheme(.dark)
        .dynamicTypeSize(.large)   // 字号锁定
        .alert("电台不能缓存", isPresented: $radioCacheNote818) {
            Button("好", role: .cancel) {}
        } message: { Text("电台是直播流，没有可下载的源文件，无法缓存到本机。") }
        .onAppear {
            AlbumSheetGate935.sheetOpened935()
            if gateToken941 == nil { gateToken941 = MenuGate.opened(tracked: true) }
        }
        .onDisappear {
            AlbumSheetGate935.sheetClosed935()
            if let t = gateToken941 { gateToken941 = nil; MenuGate.closed(t) }
        }
    }

    // MARK: 管理组（多选/移到/删除为用户原样；其余为原菜单条件功能件）
    @ViewBuilder private var manageRows807: some View {
        Group {
            if unfavorite807 {
                row("heart.slash", "取消收藏专辑", destructive: true) { fav.toggleAlbum(album.id) }
            }
            if let t = single {
                if unfavorite807 { SheetDivider() }
                row(fav.isTrackFavorite(t.id) ? "heart.slash" : "heart",
                    fav.isTrackFavorite(t.id) ? "取消收藏" : "收藏") { fav.toggleTrack(t.id) }
                SheetDivider()
                row("text.insert", "下一首播放") { MusicPlayer.shared.playNext(t) }
                SheetDivider()
                row("text.append", "加入播放队列") { MusicPlayer.shared.addToQueue([t]) }
                if !isRadio, let stack807, !t.albumArtistName.isEmpty,
                   MusicStore.shared.kind(of: t) == .music {
                    SheetDivider()
                    row("person", "前往歌手", presenting935: true) {
                        NotificationCenter.default.post(name: .musicOpenRoute, object: nil,
                                                        userInfo: ["stack": stack807,
                                                                   "route": MusicRoute.artist(MusicEntity.artistID(t.albumArtistName))])
                    }
                }
            }
            if let onSelect, tracks.count > 1 {
                if unfavorite807 || single != nil { SheetDivider() }
                row("checkmark.circle", "多选删除源文件…", presenting935: true) {
                    // 935 统一延迟口径：等 sheet 收完再进选择模式（选择条在页面底部）
                    onSelect()
                }
            }
            if let t = tracks.first, !isRadio, Set(tracks.map(\.albumKey)).count == 1 {
                if unfavorite807 || single != nil || (onSelect != nil && tracks.count > 1) { SheetDivider() }
                row(kindIcon807(t), kindTitle807(t)) { markKind807(t) }
            }
            if !tracks.isEmpty, !isRadio {
                SheetDivider()
                row("trash", "删除这 \(tracks.count) 首歌曲（源文件）…", destructive: true, presenting935: true) {
                    let list = tracks
                    // 935 统一延迟口径：删除确认宿主在根部，等 sheet 收完再弹确认（带确认，不直接删）
                    MusicDeleteCenter.shared.request(list)
                }
            }
        }
    }

    private func kindTitle807(_ t: MusicTrack) -> String {
        MusicStore.shared.kind(of: t) == .music ? "移到有声书" : "移到音乐"
    }
    private func kindIcon807(_ t: MusicTrack) -> String {
        MusicStore.shared.kind(of: t) == .music ? "book" : "music.note"
    }
    /// 同 KindMarkButton 逻辑：整张专辑换到另一边
    private func markKind807(_ t: MusicTrack) {
        let store = MusicStore.shared
        let key = t.albumKey
        let folderMusic = store.folderKind(of: t) == .music
        if store.kind(of: t) == .music {
            prefs.update(key) { $0.asMusic = false; $0.asBook = folderMusic }
        } else {
            prefs.update(key) { $0.asBook = false; $0.asMusic = !folderMusic }
        }
    }

    // MARK: 顶部
    private var header: some View {
        HStack(spacing: 13) {
            MusicCover(cover: album.cover, size: 50, corner: 12, gen: (album.title, album.artist))
            VStack(alignment: .leading, spacing: 2) {
                AlbumTitle886(rawTitle: album.title, size: 19, weight: .semibold, tint: Color.white, badgeTint: Color.white.opacity(0.6))   // 886 深色弹窗白标
                Text(subtitle).font(.system(size: 14)).foregroundStyle(.white.opacity(0.55))
            }
            Spacer()
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 6)
        .padding(.bottom, 14)
    }

    // MARK: 四个快捷键
    private var quickActions: some View {
        HStack(spacing: 10) {
            quick("play.fill", "播放") { MusicPlayer.shared.play(tracks) }
            quick("shuffle", "随机播放") { MusicPlayer.shared.play(tracks, shuffled: true) }
            NavigationLink { playlistPicker807 } label: { quickLabel("text.badge.plus", "加入歌单") }
                .buttonStyle(.plain)
            if allCached {
                quick("arrow.down.circle.dotted", "删缓存") { tracks.forEach { offline.remove($0) } }
            } else if isRadio {
                // 818 电台 download 会静默失败（无源文件），改提示且不关弹窗
                Button { radioCacheNote818 = true } label: { quickLabel("arrow.down.circle", "缓存") }
                    .buttonStyle(.plain)
            } else {
                quick("arrow.down.circle", "缓存") { offline.download(tracks) }
            }
        }
        .disabled(tracks.isEmpty)
        .opacity(tracks.isEmpty ? 0.4 : 1)
    }

    private func quick(_ icon: String, _ text: String, _ action: @escaping () -> Void) -> some View {
        Button { dismiss(); action() } label: { quickLabel(icon, text) }
            .buttonStyle(.plain)
    }

    private func quickLabel(_ icon: String, _ text: String) -> some View {
        VStack(spacing: 4) {
            Image(systemName: icon).font(.system(size: 18, weight: .semibold))
            Text(text).font(.system(size: 13))
        }
        .foregroundStyle(.white)
        .frame(maxWidth: .infinity)
        .frame(height: 56)
        .sheetGroupGlass(radius: 18)
    }

    // MARK: 二级页（加入歌单 / 修改分类 / 刮削单曲）
    private var playlistPicker807: some View {
        pickerPage807("加入歌单") {
            row("plus", "新建歌单并加入") {
                user.newPlaylist("新歌单 \(user.playlists.count + 1)", tracks: tracks.map(\.id))
            }
            ForEach(user.playlists) { p in
                SheetDivider()
                row("music.note.list", p.name) { user.add(tracks.map(\.id), to: p.id) }
            }
        }
    }

    private var categoryPicker807: some View {
        pickerPage807("修改分类") {
            row(currentRegion807 == nil ? "checkmark" : "wand.and.stars", "自动") {
                regions.setAlbum(album.id, nil)
            }
            ForEach(regionOptions807, id: \.code) { t in
                SheetDivider()
                row(currentRegion807 == t ? "checkmark" : "globe", t.title) {
                    regions.setAlbum(album.id, t)
                }
            }
        }
    }

    private var currentRegion807: RegionTag? { regions.manualTag(album: album.id) }

    private var regionOptions807: [RegionTag] {
        var o = [RegionTag(.cpop), RegionTag(.cpop, .mandarin), RegionTag(.cpop, .cantonese)]
        o += MusicRegion.allCases.filter { $0 != .cpop }.map { RegionTag($0) }
        return o
    }

    private var trackScrapePicker807: some View {
        pickerPage807("刮削单曲元数据") {
            ForEach(Array(tracks.enumerated()), id: \.element.id) { i, t in
                if i > 0 { SheetDivider() }
                row("music.note", t.title.isEmpty ? "未知歌曲" : t.title, presenting935: true) {
                    MusicEditCenter.shared.show(.scrape(t), white785: white785)
                }
            }
        }
    }

    private func pickerPage807(_ title: String, @ViewBuilder rows: () -> some View) -> some View {
        ScrollView {
            VStack(spacing: 0) { rows() }
                .sheetGroupGlass()
                .padding(.horizontal, 16)
                .padding(.top, 20)
                .padding(.bottom, 24)
                .frame(maxWidth: 560)
                .frame(maxWidth: .infinity)
        }
        .scrollIndicators(.hidden)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
    }

    // MARK: 行
    private func sectionTitle(_ t: String) -> some View {
        Text(t).font(.system(size: 13, weight: .medium))
            .foregroundStyle(.white.opacity(0.5))
            .padding(.horizontal, 8).padding(.bottom, 7)
    }

    private func rowLabel(_ icon: String, _ text: String, chevron: Bool = false, destructive: Bool = false) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).font(.system(size: 18)).frame(width: 22)
            Text(text).font(.system(size: 16)).lineLimit(1)
            Spacer()
            if chevron {
                Image(systemName: "chevron.right")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(.white.opacity(0.3))
            }
        }
        .foregroundStyle(destructive ? Color(red: 1, green: 0.42, blue: 0.42) : .white)
        .padding(.horizontal, 16)
        .frame(minHeight: 52)
        .contentShape(.rect)
    }

    private func row(_ icon: String, _ text: String, destructive: Bool = false,
                     presenting935: Bool = false,
                     _ action: @escaping () -> Void) -> some View {
        Button {
            dismiss()
            // 935 呈现类等收起走完再执行（统一 0.45+代次）；非呈现类
            // （收藏/队列/分类/移类等）立刻执行，功能不延迟不丢
            if presenting935 { AlbumSheetGate935.afterDismiss935(action) } else { action() }
        } label: { rowLabel(icon, text, destructive: destructive) }
            .buttonStyle(.plain)
    }

    private func navRow<D: View>(_ icon: String, _ text: String,
                                 @ViewBuilder destination: @escaping () -> D) -> some View {
        NavigationLink(destination: destination) { rowLabel(icon, text, chevron: true) }
            .buttonStyle(.plain)
    }
}

// MARK: - 接入：专辑卡片长按（删 .lockedContextMenu { MusicAlbumMenu }）
// simultaneousGesture 与 NavigationLink/Button 并行识别（同漫画 572 教训：
// onLongPressGesture 挂按钮外层会被按压手势吞掉）；maximumDistance 12 让滚动取消长按；
// onEnded 按满 0.35s 才触发，短点按只进详情/播放不弹弹窗。Cover Flow 515 口径不变，只换弹窗。
private struct AlbumLongPress807: ViewModifier {
    var album: MusicAlbum
    var onSelect: (() -> Void)? = nil
    var unfavorite807 = false
    @State private var actionAlbum: MusicAlbum?
    @State private var openTask935: Task<Void, Never>?
    @Environment(\.isWhitePage758) private var white785
    @Environment(\.musicStackID) private var stack807

    /// 935 打开仲裁：上一份专辑弹窗刚关不足 0.45 秒时延迟呈现，
    /// 直接置 item 会被收起动画吞且 actionAlbum 卡非 nil 再也打不开；
    /// 打开意图同时作废上一份弹窗待执行的呈现类延迟动作。
    private func open935() {
        AlbumSheetGate935.cancelPending935()
        openTask935?.cancel()
        let wait935 = AlbumSheetGate935.reopenWait935()
        if wait935 <= 0 {
            actionAlbum = album
        } else {
            let target = album
            openTask935 = Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(wait935 * 1_000_000_000))
                guard !Task.isCancelled else { return }
                actionAlbum = target
            }
        }
    }

    func body(content: Content) -> some View {
        content
            // 818 H6 同漫画 572：长按触发（弹窗已开）后禁用底层，手指松开不再
            // 穿透推页/CoverFlow 播放暂停/取消收藏/勾选；弹窗关掉自动恢复
            .disabled(actionAlbum != nil)
            .simultaneousGesture(
                LongPressGesture(minimumDuration: 0.35, maximumDistance: 12)
                    .onEnded { _ in
                        UIImpactFeedbackGenerator(style: .medium).impactOccurred()
                        open935()
                    }
            )
            .accessibilityAction(named: "专辑操作") { open935() }   // 818 VoiceOver 无长按等价动作补齐
            .onDisappear { openTask935?.cancel(); openTask935 = nil }
            .sheet(item: $actionAlbum) { a in
                AlbumActionSheet(album: a, onSelect: onSelect,
                                 unfavorite807: unfavorite807,
                                 white785: white785, stack807: stack807)
            }
    }
}

extension View {
    func albumLongPress807(_ album: MusicAlbum, onSelect: (() -> Void)? = nil,
                           unfavorite807: Bool = false) -> some View {
        modifier(AlbumLongPress807(album: album, onSelect: onSelect,
                                   unfavorite807: unfavorite807))
    }
}
