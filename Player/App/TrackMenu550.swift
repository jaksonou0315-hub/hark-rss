import SwiftUI

// MARK: - 单曲 ⋯ 底部弹窗（1.23.552，音乐菜单全部底部弹出）
// 550 歌曲行锚定卡 / 551 播放页底部弹窗统一为 MusicSheet552 规格：
// 头封面 50 + 歌名 + 歌手 · 专辑；歌曲行快捷排下一首/加入队列/
// 加入歌单/收藏，播放页快捷排收藏/加入歌单/缓存/睡眠定时；
// 分组组卡、行高 46、删除红字单独垫底二次确认。
// 单首菜单无「多选删除」（多选只走页面选择模式）。

/// 851 音乐/有声书轻提示中心：宿主挂 TrackMenu550Host（根部 overlay，常驻），
/// 缓存/歌单/歌词/模式等动作的成功失败都走这里，不再零反馈或假成功。
@MainActor
final class MusicToast851: ObservableObject {
    static let shared = MusicToast851()
    @Published private(set) var text: String?
    private var gen = 0
    private init() {}
    func show(_ t: String, seconds: Double = 2.2) {
        gen += 1
        let g = gen
        withAnimation(.spring(response: 0.3, dampingFraction: 0.85)) { text = t }
        Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(max(0.5, seconds) * 1_000_000_000))
            guard g == MusicToast851.shared.gen else { return }
            withAnimation(.easeOut(duration: 0.25)) { MusicToast851.shared.text = nil }
        }
    }
}

/// 933 详情/菜单「重新读取标签」统一反馈：开始有提示、进度走底部胶囊
/// （scanning）、结果 toast 明说（原 lastResult 只在频道主页小字，详情零提示）
@MainActor
func readTagsToast933(_ tracks: [MusicTrack], title: String) {
    guard !tracks.isEmpty else { MusicToast851.shared.show("没有可读取标签的内容"); return }
    MusicToast851.shared.show("正在读取 \(title) 的标签…")
    Task { @MainActor in
        await MusicStore.shared.readTags(tracks: tracks, title: title)
        let st = tracks.first.flatMap { MusicStore.store(folderId: $0.folderId) } ?? MusicStore.shared
        MusicToast851.shared.show(st.lastResult ?? "\(title)标签读取完成", seconds: 3.5)
    }
}

@MainActor
final class TrackMenu550Center: ObservableObject {
    static let shared = TrackMenu550Center()

    struct Item {
        let id = UUID()
        var track: MusicTrack
        /// 已在歌手页（常听排行）：隐藏「前往歌手」
        var hideArtist = false
        /// 所在导航栈（前往歌手推入用），nil 且无 onGoto 时隐藏前往歌手
        var stack: String? = nil
        var onGoto: ((MusicRoute) -> Void)? = nil
        var onLyrics: (() -> Void)? = nil
        /// 有声书单集自己的「编辑标签」
        var onEdit: (() -> Void)? = nil
        /// 播放页 ⋯：快捷排与分组走播放页版（睡眠定时/歌曲信息）
        var playerSheet = false
        /// 781 打开时所在页是否音乐白页（宿主在根部 overlay，环境传不进来，按钮打开时捕获）；
        /// 白页行菜单白底深字，播放页/深色页原深底（playerSheet 时宿主强制忽略）
        var white781 = false
    }

    @Published private(set) var item: Item?
    /// 935 代次 + 待办任务：关菜单延迟执行的呈现类动作、延迟打开的
    /// 新菜单都带代次；期间用户又开/关菜单，旧的作废，不迟到弹出
    /// 盖住新菜单、也不把新菜单清掉。
    private var gen935 = 0
    private var pendingShow935: Task<Void, Never>?
    private var pendingPresent935: Task<Void, Never>?
    private var gateToken941: UUID?   // 941 MenuGate 持有者 token（原布尔匿名计数）
    private var lastClose935 = Date.distantPast

    func show(_ newItem: Item) {
        gen935 += 1
        pendingPresent935?.cancel(); pendingPresent935 = nil
        pendingShow935?.cancel(); pendingShow935 = nil
        let gen = gen935
        // 935 已有菜单开着、或刚关不足 0.45 秒（系统 sheet 还在收）：
        // 先关旧的、等收完再开新的，直接替换会被系统吞且状态卡住
        let wait935: Double
        if item != nil {
            closeCurrent935()
            wait935 = 0.45
        } else {
            wait935 = max(0, 0.45 - Date().timeIntervalSince(lastClose935))
        }
        if wait935 <= 0 {
            present935(newItem)
        } else {
            pendingShow935 = Task { @MainActor in
                try? await Task.sleep(nanoseconds: UInt64(wait935 * 1_000_000_000))
                guard !Task.isCancelled, gen == gen935 else { return }
                pendingShow935 = nil
                present935(newItem)
            }
        }
    }

    private func present935(_ newItem: Item) {
        if gateToken941 == nil { gateToken941 = MenuGate.opened(tracked: true) }   // 开着锁后台刷新，菜单不跳
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { item = newItem }
    }

    private func closeCurrent935() {
        guard item != nil else { return }
        if let t = gateToken941 { gateToken941 = nil; MenuGate.closed(t) }
        lastClose935 = Date()
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { item = nil }
    }

    func close() {
        gen935 += 1
        pendingShow935?.cancel(); pendingShow935 = nil
        pendingPresent935?.cancel(); pendingPresent935 = nil
        closeCurrent935()
    }

    /// 935 按 id 关：旧菜单迟到的关闭回调（SystemSheet623 下滑后
    /// 0.35 秒）不许清掉这期间新开的菜单
    func close935(ifID id: UUID) {
        guard item?.id == id else { return }
        close()
        // 本回调是下滑后延迟 0.35 秒才到的，收起动画其实已走完，
        // 上次关闭时刻按回调前 0.35 秒算，立刻重开不用再等一轮
        lastClose935 = Date().addingTimeInterval(-0.35)
    }

    /// 关菜单后再执行非呈现动作（下一首/收藏/缓存/歌单等）：延迟只为
    /// 等菜单动画，期间开了新菜单也照常执行，功能不丢。
    func run(_ action: @escaping () -> Void) {
        close()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { action() }   // 623 等系统 sheet 收完
    }

    /// 935 关菜单后再执行呈现类动作（删除确认/编辑弹窗/推入歌手专辑/
    /// 搜歌词）：带代次，延迟期间用户又开新菜单或关菜单则作废，
    /// 不迟到弹出盖住新菜单（旧版无代次，旧动作会打在新状态上）。
    func runPresenting935(_ action: @escaping () -> Void) {
        close()
        gen935 += 1
        let gen = gen935
        pendingPresent935?.cancel()
        pendingPresent935 = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 450_000_000)
            guard !Task.isCancelled, gen == gen935 else { return }
            pendingPresent935 = nil
            action()
        }
    }
}

/// 行尾 / 播放页 ⋯ 钮：点按把歌曲交给菜单中心，底部弹出
struct TrackMenu550Button<L: View>: View {
    var track: MusicTrack
    var hideArtist = false
    var onGoto: ((MusicRoute) -> Void)? = nil
    var onLyrics: (() -> Void)? = nil
    var onEdit: (() -> Void)? = nil
    var playerSheet = false
    private let labelContent: L
    @Environment(\.musicStackID) private var stack
    @Environment(\.isWhitePage758) private var white781   // 781 打开时捕获白页标记传给根部宿主

    init(track: MusicTrack, hideArtist: Bool = false,
         onGoto: ((MusicRoute) -> Void)? = nil, onLyrics: (() -> Void)? = nil,
         onEdit: (() -> Void)? = nil, playerSheet: Bool = false,
         @ViewBuilder label: () -> L) {
        self.track = track
        self.hideArtist = hideArtist
        self.onGoto = onGoto
        self.onLyrics = onLyrics
        self.onEdit = onEdit
        self.playerSheet = playerSheet
        self.labelContent = label()
    }

    var body: some View {
        Button {
            TrackMenu550Center.shared.show(.init(track: track, hideArtist: hideArtist,
                                                 stack: stack, onGoto: onGoto,
                                                 onLyrics: onLyrics, onEdit: onEdit,
                                                 playerSheet: playerSheet,
                                                 white781: white781 && !playerSheet))
        } label: { labelContent }
            .buttonStyle(.plain)
    }
}

/// 根部 overlay 宿主（挂在播放页覆盖层之后，行菜单/播放页菜单都盖得住）
struct TrackMenu550Host: View {
    @ObservedObject private var center = TrackMenu550Center.shared
    @EnvironmentObject private var artworkEngine: CinematicArtworkBackgroundEngine
    @ObservedObject private var user = MusicUserData.shared
    @ObservedObject private var fav = FavoriteManager.shared
    @ObservedObject private var offline = MusicOffline.shared
    @ObservedObject private var player552 = MusicPlayer.shared
    @ObservedObject private var toast851 = MusicToast851.shared
    @State private var playlistOpen = false
    @State private var metaOpen = false
    @State private var sleepOpen552 = false
    @State private var infoOpen552 = false

    var body: some View {
        ZStack {
            if let item = center.item {
                if item.playerSheet {
                    // 652 播放页三点菜单按新 HTML：623 fixed 62% 贴底盖底栏、底 #1c1c1f，
                    // 内容内部滚动可上拉 large；歌曲行菜单仍走 MusicSheet552 fit 不变
                    SystemSheet623(size: .fixed, glass787: true,   // 787 玻璃底圆角38无presentationBackground
                                   onClose: { center.close935(ifID: item.id) }) {   // 935 旧菜单迟到关闭不误清新菜单
                        ScrollView(showsIndicators: false) {
                            VStack(spacing: 0) { playerContent552(item) }
                                .padding(.horizontal, 16)
                                .padding(.top, 24)
                                .padding(.bottom, 20)
                                .frame(maxWidth: 560)
                                .frame(maxWidth: .infinity)
                        }
                        .environment(\.colorScheme, .dark)
                        .environment(\.isWhitePage758, false)   // 787 玻璃底白字，不随打开前白页翻白
                        .environment(\.isSheetGlass787, true)
                        .preferredColorScheme(.dark)
                        .dynamicTypeSize(.large)   // 字号锁定
                        .foregroundStyle(Color.white)
                    }
                    .id(item.id)   // 935 同行菜单：换菜单换身份
                } else {
                    // 781 把打开时捕获的白页标记传给 MusicSheet552：白页白底深字、深页原深底；
                    // 菜单内头/快捷/分组/行/子行走 MusicSheet552 组件的白分支（粉心见 rowContent552）
                    MusicSheet552(tint: tint552, glass787: true, onClose: { center.close935(ifID: item.id) }) {
                        rowContent552(item)
                    }
                    .environment(\.isWhitePage758, item.white781)
                    .id(item.id)   // 935 换菜单换身份：旧 sheet 视图不复用，新菜单必呈现
                }
            }
        }
        // 1039 宿主撑满全屏：无菜单时 ZStack 尺寸塌成 0 被根层摆到屏幕中央，
        // 扫描胶囊/toast 锚中线且宽度提案 0、文字压没成灰/黑椭圆（封面/标题上）。
        // 无菜单不吃点按（胶囊/toast 本就 allowsHitTesting false），菜单打开原行为保留
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .allowsHitTesting(center.item != nil)
        // 933 音乐/有声书播放覆盖层打开时忙碌胶囊也挂这里（根层在覆盖层之上）；
        // 没打开时频道主页/推入页各有自己的，不重复叠
        .modifier(ScanCapsule933(bottom933: 110, enabled933: MusicExpand.shared.presented))
        .overlay(alignment: .top) {
            if let t = toast851.text {
                Text(t)
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .lineLimit(4).multilineTextAlignment(.center)   // 933 长结果（刮削/导入汇总）不截断
                    .padding(.horizontal, 15).padding(.vertical, 8)
                    .background(Capsule().fill(Color.black.opacity(0.72)))
                    .overlay(Capsule().stroke(Color.white.opacity(0.18), lineWidth: 0.5))
                    .padding(.horizontal, 24).padding(.top, 8)
                    .transition(.move(edge: .top).combined(with: .opacity))
                    .allowsHitTesting(false)
            }
        }
        .onChange(of: center.item?.id) { _, _ in
            playlistOpen = false
            metaOpen = false
            sleepOpen552 = false
            infoOpen552 = false
        }
    }

    /// 弹窗底色按背景引擎主色派生（专辑页即专辑色调），无主色退 HTML 蓝灰
    private var tint552: Color {
        artworkEngine.current?.primary
            ?? Color(red: 84 / 255, green: 104 / 255, blue: 128 / 255)
    }

    private func isRadio(_ t: MusicTrack) -> Bool { RadioStore.isRadio(t) }

    private func showArtist(_ item: TrackMenu550Center.Item) -> Bool {
        !item.hideArtist && !isRadio(item.track)
            && (item.onGoto != nil || item.stack != nil)
            && !item.track.albumArtistName.isEmpty
    }

    private func head552(_ t: MusicTrack) -> some View {
        MusicSheetHead552(
            title: t.title.isEmpty ? "未知歌曲" : t.title,
            // 973 MV 菜单头只显歌手：album="MV" 是类型标记，显成「歌手 · MV」像专辑名
            subtitle: [ArtistAlias.display(t.artist), t.isMV914 ? "" : t.album]
                .filter { !$0.isEmpty }.joined(separator: " · ")
        ) {
            MusicCover(cover: t.cover, size: 50, corner: 10)
        }
    }

    /// 652 播放页菜单头：封面 48 圆角 10 + 歌名 16/700 + 副题歌手 · 专辑 12 白55%
    private func head652(_ t: MusicTrack) -> some View {
        let sub652 = [ArtistAlias.display(t.artist), t.isMV914 ? "" : t.album]   // 973 MV 同上不显假专辑
            .filter { !$0.isEmpty }.joined(separator: " · ")
        return HStack(spacing: 12) {
            MusicCover(cover: t.cover, size: 48, corner: 10)
            VStack(alignment: .leading, spacing: 2) {
                Text(t.title.isEmpty ? "未知歌曲" : t.title)
                    .font(.system(size: 16, weight: .bold)).foregroundStyle(Color.white)
                    .lineLimit(1).minimumScaleFactor(0.7)
                if !sub652.isEmpty {
                    Text(sub652).font(.system(size: 12))
                        .foregroundStyle(Color.white.opacity(0.55))
                        .lineLimit(1).minimumScaleFactor(0.7)
                }
            }
            Spacer(minLength: 0)
        }
        .padding(.horizontal, 4).padding(.bottom, 14)
    }

    // MARK: 歌曲行版（HTML 6_歌曲行）

    @ViewBuilder private func rowContent552(_ item: TrackMenu550Center.Item) -> some View {
        let t = item.track
        head552(t)
        // 快捷排：下一首 / 加入队列 / 加入歌单 / 收藏
        HStack(spacing: 8) {
            MusicSheetQuick552(title: "下一首", icon: "text.insert") {
                center.run { MusicPlayer.shared.playNext(t) }
            }
            MusicSheetQuick552(title: "加入队列", icon: "text.append") {
                center.run { MusicPlayer.shared.addToQueue([t]) }
            }
            MusicSheetQuick552(title: "加入歌单", icon: "text.badge.plus", open: playlistOpen) {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    playlistOpen.toggle()
                }
            }
            MusicSheetQuick552(title: fav.isTrackFavorite(t.id) ? "已收藏" : "收藏",
                               icon: fav.isTrackFavorite(t.id) ? "heart.fill" : "heart",
                               pinkHeart652: item.white781 && fav.isTrackFavorite(t.id)) {   // 781 白菜单已收藏粉心保留（深底行菜单原白心不变）
                center.run { FavoriteManager.shared.toggleTrack(t.id) }
            }
        }
        .padding(.bottom, 12)
        if playlistOpen { playlistGroup552(t) }
        // 组：缓存 / 前往歌手（+ 前往专辑/在线搜索歌词，调用方给了才有）
        MusicSheetGroup552 {
            if offline.isCached(t) {
                MusicSheetRow552(title: "删除本机缓存", icon: "arrow.down.circle.dotted") {
                    center.run { offline.remove(t); MusicToast851.shared.show("已删除本机缓存") }
                }
            } else {
                MusicSheetRow552(title: "缓存到本机", icon: "arrow.down.circle") {
                    center.run { offline.download([t]) }
                }
            }
            if showArtist(item) {
                MusicSheetSep552()
                MusicSheetRow552(title: "前往歌手", icon: "person") {
                    center.runPresenting935 { gotoArtist(item) }
                }
            }
            if let onGoto = item.onGoto, !isRadio(t), !t.isMV914 {   // 973 MV 无专辑，前往落空白页，隐藏
                MusicSheetSep552()
                MusicSheetRow552(title: "前往专辑", icon: "record.circle") {
                    center.runPresenting935 { onGoto(.album(t.albumKey)) }
                }
            }
            if let onLyrics = item.onLyrics {
                MusicSheetSep552()
                MusicSheetRow552(title: "在线搜索歌词", icon: "text.magnifyingglass") {
                    center.runPresenting935(onLyrics)
                }
            }
        }
        if !isRadio(t) {
            metaGroup552(item)
            deleteGroup552(t)
        }
    }

    // MARK: 播放页版（HTML 7_播放页）

    @ViewBuilder private func playerContent552(_ item: TrackMenu550Center.Item) -> some View {
        let t = item.track
        head652(t)
        // 快捷四格高64平淡底白8%圆角14（652）：收藏 / 加入歌单 / 缓存 / 睡眠定时
        HStack(spacing: 8) {
            MusicSheetQuick552(title: fav.isTrackFavorite(t.id) ? "已收藏" : "收藏",
                               icon: fav.isTrackFavorite(t.id) ? "heart.fill" : "heart",
                               flat652: true, pinkHeart652: fav.isTrackFavorite(t.id)) {
                center.run { FavoriteManager.shared.toggleTrack(t.id) }
            }
            MusicSheetQuick552(title: "加入歌单", icon: "text.badge.plus", open: playlistOpen, flat652: true) {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    playlistOpen.toggle(); sleepOpen552 = false
                }
            }
            if offline.isCached(t) {
                MusicSheetQuick552(title: "删缓存", icon: "arrow.down.circle.dotted", flat652: true) {
                    center.run { offline.remove(t); MusicToast851.shared.show("已删除本机缓存") }
                }
            } else {
                MusicSheetQuick552(title: "缓存", icon: "arrow.down.circle", flat652: true) {
                    center.run { offline.download([t]) }
                }
            }
            MusicSheetQuick552(title: sleepLabel552, icon: "moon.zzz", open: sleepOpen552, flat652: true) {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    sleepOpen552.toggle(); playlistOpen = false
                }
            }
        }
        .padding(.bottom, 12)
        if playlistOpen { playlistGroup552(t, flat652: true) }
        if sleepOpen552 {
            MusicSheetGroup552(flat652: true) {
                MusicSheetSubRow552(title: "关闭睡眠定时",
                                    icon: player552.sleepAt == nil && !player552.sleepChapterEnd ? "checkmark" : "moon") {
                    center.run { player552.setSleep(minutes: nil) }
                }
                MusicSheetSubRow552(title: "这首结束",
                                    icon: player552.sleepChapterEnd ? "checkmark" : "text.badge.checkmark") {
                    center.run { player552.setSleep(minutes: nil, chapterEnd: true) }
                }
                ForEach([5, 10, 15, 30, 45, 60, 90], id: \.self) { m in
                    MusicSheetSubRow552(title: "\(m) 分钟", icon: "timer") {
                        center.run { player552.setSleep(minutes: m) }
                    }
                }
            }
        }
        // 组 1：前往专辑 / 前往歌手（973 MV 无专辑只留前往歌手，两者皆无不建空组）
        if (item.onGoto != nil && !t.isMV914) || showArtist(item) {
            MusicSheetGroup552(flat652: true) {
                if let onGoto = item.onGoto, !isRadio(t), !t.isMV914 {
                    MusicSheetRow552(title: "前往专辑", icon: "record.circle", flat652: true) {
                        center.runPresenting935 { onGoto(.album(t.albumKey)) }
                    }
                    if showArtist(item) { MusicSheetSep552(flat652: true) }
                }
                if showArtist(item) {
                    MusicSheetRow552(title: "前往歌手", icon: "person", flat652: true) {
                        center.runPresenting935 { gotoArtist(item) }
                    }
                }
            }
        }
        // 组 2：搜索歌词 / 歌曲信息（右显真实音质）
        MusicSheetGroup552(flat652: true) {
            if let onLyrics = item.onLyrics {
                MusicSheetRow552(title: "搜索歌词", icon: "text.magnifyingglass", flat652: true) {
                    center.runPresenting935(onLyrics)
                }
                MusicSheetSep552(flat652: true)
            }
            MusicSheetRow552(title: "歌曲信息", icon: "info.circle",
                             value: quality552(t), chevron: true, open: infoOpen552, flat652: true) {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    infoOpen552.toggle()
                }
            }
            if infoOpen552 { infoRows552(t) }
        }
        if !isRadio(t) {
            metaGroup552(item, flat652: true)
            deleteGroup552(t, flat652: true)
        }
    }

    // MARK: 共用组

    private func playlistGroup552(_ t: MusicTrack, flat652: Bool = false) -> some View {
        MusicSheetGroup552(flat652: flat652) {
            MusicSheetSubRow552(title: "新建歌单并加入", icon: "plus") {
                center.run {
                    let p = user.newPlaylist("新歌单 \(user.playlists.count + 1)", tracks: [t.id])
                    MusicToast851.shared.show("已加入歌单「\(p.name)」")
                }
            }
            if user.playlists.count > 4 {
                ScrollView(showsIndicators: false) {
                    VStack(spacing: 0) { playlistRows552(t) }
                }
                .frame(height: 184)
            } else {
                playlistRows552(t)
            }
        }
    }

    @ViewBuilder private func playlistRows552(_ t: MusicTrack) -> some View {
        ForEach(user.playlists) { p in
            MusicSheetSubRow552(title: p.name, icon: p.tracks.contains(t.id) ? "checkmark" : "music.note.list") {
                center.run {
                    if p.tracks.contains(t.id) {
                        MusicToast851.shared.show("已在歌单「\(p.name)」里")
                    } else {
                        user.add([t.id], to: p.id)
                        MusicToast851.shared.show("已加入歌单「\(p.name)」")
                    }
                }
            }
        }
    }

    /// 标签与元数据›（编辑/刮削/重新读取收二级）/ 移到有声书
    private func metaGroup552(_ item: TrackMenu550Center.Item, flat652: Bool = false) -> some View {
        let t = item.track
        return MusicSheetGroup552(flat652: flat652) {
            MusicSheetRow552(title: "标签与元数据", icon: "tag", chevron: true, open: metaOpen, flat652: flat652) {
                withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                    metaOpen.toggle()
                }
            }
            if metaOpen {
                if let onEdit = item.onEdit {
                    MusicSheetSubRow552(title: "编辑标签", icon: "pencil") { center.runPresenting935(onEdit) }
                } else {
                    MusicSheetSubRow552(title: "编辑标签", icon: "pencil") {
                        center.runPresenting935 { MusicEditCenter.shared.show(.track(t), white785: item.white781) }   // 785 白页行菜单进编辑弹窗白底，播放页菜单恒深
                    }
                    if !t.isMV914 {   // 973 MV 刮削写不进 mvs，不留假入口
                        MusicSheetSubRow552(title: "刮削元数据", icon: "wand.and.stars") {
                            center.runPresenting935 { MusicEditCenter.shared.show(.scrape(t), white785: item.white781) }   // 785 同上刮削弹窗
                        }
                    }
                }
                MusicSheetSubRow552(title: "重新读取标签", icon: "tag") {
                    center.run {
                        readTagsToast933([t], title: "「\(t.title)」")
                    }
                }
            }
            if !t.isMV914 {   // 973 MV 不能移到有声书（整张「MV 专辑」一起移更错），连分隔线一起藏
                MusicSheetSep552(flat652: flat652)
                kindRow552(t, flat652: flat652)
            }
        }
    }

    private func deleteGroup552(_ t: MusicTrack, flat652: Bool = false) -> some View {
        MusicSheetGroup552(last: true, flat652: flat652) {
            MusicSheetRow552(title: "删除源文件…", icon: "trash", red: true, flat652: flat652) {
                center.runPresenting935 { MusicDeleteCenter.shared.request([t]) }
            }
        }
    }

    /// 前往歌手：播放页走 onGoto（收起播放页再推），行菜单推入所在导航栈
    private func gotoArtist(_ item: TrackMenu550Center.Item) {
        let t = MusicStore.track(item.track.id) ?? item.track
        let route = MusicRoute.artist(MusicEntity.artistID(t.albumArtistName))
        if let onGoto = item.onGoto {
            onGoto(route)
        } else if let stack = item.stack {
            NotificationCenter.default.post(name: .musicOpenRoute, object: nil,
                                            userInfo: ["stack": stack, "route": route])
        }
    }

    /// 移到有声书 / 移到音乐（整张专辑一起移，同 KindMarkButton 逻辑，一行文案）
    @ViewBuilder private func kindRow552(_ t: MusicTrack, flat652: Bool = false) -> some View {
        let store = MusicStore.shared
        let key = t.albumKey
        let folderMusic = store.folderKind(of: t) == .music
        if store.kind(of: t) == .music {
            MusicSheetRow552(title: "移到有声书", icon: "book", flat652: flat652) {
                center.run { BookPrefs.shared.update(key) { $0.asMusic = false; $0.asBook = folderMusic } }
            }
        } else {
            MusicSheetRow552(title: "移到音乐", icon: "music.note", flat652: flat652) {
                center.run { BookPrefs.shared.update(key) { $0.asBook = false; $0.asMusic = !folderMusic } }
            }
        }
    }

    private var sleepLabel552: String {
        if player552.sleepChapterEnd { return "这首结束" }
        if let end = player552.sleepAt {
            let m = max(1, Int((end.timeIntervalSinceNow / 60).rounded()))
            return "睡眠 \(m) 分"
        }
        return "睡眠定时"
    }

    /// 歌曲信息右值：当前曲真实音质（player.quality），读不到诚实占位
    private func quality552(_ t: MusicTrack) -> String {
        guard player552.current?.id == t.id else { return "" }
        if !player552.quality.isEmpty { return player552.quality }
        return player552.qualityPending ? "读取中" : "格式未知"
    }

    @ViewBuilder private func infoRows552(_ t: MusicTrack) -> some View {
        let rows: [(String, String)] = [
            ("歌手", ArtistAlias.display(t.artist)),
            // 973 MV 信息行不把类型标记当专辑名，明说类型
            t.isMV914 ? ("类型", "MV") : ("专辑", t.album),
            ("年份", t.year.map { String($0) } ?? ""),
            ("曲序", t.track.map { String($0) } ?? ""),
            ("时长", t.duration.map { MusicTime.text($0) } ?? ""),
            ("流派", t.genre ?? ""),
            ("音质", quality552(t)),
        ].filter { !$0.1.isEmpty }
        ForEach(rows, id: \.0) { r in
            HStack(spacing: 0) {
                Text(r.0).font(.system(size: 13)).foregroundStyle(Color.white.opacity(0.55))
                    .frame(width: 52, alignment: .leading)
                Text(r.1).font(.system(size: 13)).foregroundStyle(Color.white.opacity(0.9))
                    .lineLimit(1)
                Spacer(minLength: 8)
            }
            .padding(.leading, 54).padding(.trailing, 16)
            .frame(height: 30)
        }
    }
}
