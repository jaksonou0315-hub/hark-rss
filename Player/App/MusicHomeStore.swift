import SwiftUI
import Combine

/// 统一音乐首页状态管理（1.23.499）：Cover Flow 与背景不再各维护
/// 一套状态。Store 管状态（选中 / 正在播放 / 背景专辑 / 锁定），
/// HomeArtworkCoordinator 管去重调用，图片处理全走统一引擎。
/// 专辑用真实模型 MusicAlbum（id / cover），播放状态来自 MusicPlayer。
@MainActor
final class MusicHomeStore: ObservableObject {

    @Published var albums: [MusicAlbum] = []
    @Published var selectedAlbumID: String?
    @Published var playingAlbumID: String?
    @Published var backgroundAlbumID: String?
    @Published var isPlaying = false
    @Published var isBackgroundLocked = false

    private let coordinator: HomeArtworkCoordinator
    private var didRandomBackground = false
    // 1.23.516 随机海报初始氛围：进首页未播放随机抽真实专辑封面喂同一引擎，
    // 用户开始滑动浏览（preview）后才允许吸附 Commit 跟随中心专辑，
    // 初始 task 的 selectAlbum 不抢随机背景；播放锁定不随机。
    private var randomInitialActive = false
    private var userBrowsedSinceRandom = false
    private static let lastRandomKey = "musicHomeLastRandomPosterAlbumID"
    // 1.23.500 预览节流：最近中心 id 去重 + 120ms 时间节流（尾随补发），
    // 避免滑动时高频状态更新触发 SwiftUI 重绘。
    private var lastPreviewID: String?
    private var lastPreviewAt: Date = .distantPast
    private var pendingPreviewTask: Task<Void, Never>?

    init(engine: CinematicArtworkBackgroundEngine) {
        coordinator = HomeArtworkCoordinator(engine: engine)
    }

    var selectedAlbum: MusicAlbum? { albums.first { $0.id == selectedAlbumID } }
    var playingAlbum: MusicAlbum? {
        playingAlbumID.flatMap { id in albums.first { $0.id == id } ?? MusicStore.shared.album(id) }
    }
    var backgroundAlbum: MusicAlbum? {
        backgroundAlbumID.flatMap { id in albums.first { $0.id == id } ?? MusicStore.shared.album(id) }
    }

    /// 首页轮播专辑变化时同步（不重置选中/背景状态）。
    func syncAlbums(_ flow: [MusicAlbum]) {
        if albums.map(\.id) != flow.map(\.id) { albums = flow }
        if selectedAlbumID == nil { selectedAlbumID = flow.first?.id }
        if backgroundAlbumID == nil { backgroundAlbumID = flow.first?.id }
    }

    // MARK: Preview 拖动：只更新预览颜色，不切换背景图片
    /// 双状态机制（1.23.502）：拖动只从已缓存取色拿主辅色叠预览层，
    /// 未缓存不下载不切图；backgroundAlbumID 仍是已 Commit 的背景专辑，
    /// 吸附后 selectAlbum 才正式切封面。播放锁定中浏览不影响背景。
    func previewAlbum(_ id: String) {
        if randomInitialActive { userBrowsedSinceRandom = true }
        // 三状态分开：selected=正在浏览，playing=正在播放，
        // background=背景使用；预览只动 selected，不动 background/playing。
        if selectedAlbumID != id { selectedAlbumID = id }
        guard !isBackgroundLocked, backgroundAlbumID != id,
              lastPreviewID != id else {
            if backgroundAlbumID == id { coordinator.clearPreview() }
            return
        }
        let now = Date()
        let elapsed = now.timeIntervalSince(lastPreviewAt)
        if elapsed < 0.05 {   // 591 节流120→50ms：预览色跟手不滞后一张
            // 节流窗口内只保留最新一张，窗口结束尾随补发
            pendingPreviewTask?.cancel()
            pendingPreviewTask = Task { [weak self] in
                try? await Task.sleep(for: .milliseconds(Int((0.05 - elapsed) * 1000)))
                guard !Task.isCancelled else { return }
                self?.applyPreview(id)
            }
            return
        }
        applyPreview(id)
    }

    private func applyPreview(_ id: String) {
        guard !isBackgroundLocked, backgroundAlbumID != id else { return }
        lastPreviewID = id
        lastPreviewAt = Date()
        // 只更新预览颜色层，backgroundAlbumID 不变（仍是已 Commit 背景）
        let cover = albums.first { $0.id == id }?.cover
            ?? MusicStore.shared.album(id)?.cover
        guard let source = ArtworkSource.fromCover(cover) else {
            coordinator.clearPreview()
            return
        }
        Task { await coordinator.previewCenterArtwork(source: source) }
    }

    // MARK: Commit 吸附完成 / 确定选中：背景封面正式切换交叉淡入
    func selectAlbum(_ id: String, force: Bool = false) {
        pendingPreviewTask?.cancel()
        lastPreviewID = id
        if selectedAlbumID != id { selectedAlbumID = id }
        guard !isBackgroundLocked else { return }
        // 随机初始氛围期间、用户还没滑动浏览时，初始吸附不覆盖随机海报
        if randomInitialActive, !userBrowsedSinceRandom, !force { return }
        randomInitialActive = false
        userBrowsedSinceRandom = false
        backgroundAlbumID = id
        Task { await feed(id: id, duration: 0.8, force: force) }
    }

    // MARK: 点击播放：背景锁定到正在播放专辑
    func playAlbum(_ id: String, cover: String?) {
        randomInitialActive = false
        userBrowsedSinceRandom = false
        playingAlbumID = id
        backgroundAlbumID = id
        isPlaying = true
        isBackgroundLocked = true
        coordinator.clearPreview() // Playing 锁定：浏览预览色立即退出
        Task { await feed(id: id, cover: cover, duration: 0.65) }
    }

    // MARK: 停止播放：恢复动态背景跟随选中专辑
    func stopPlayback() {
        isPlaying = false
        isBackgroundLocked = false
        playingAlbumID = nil
        if let selectedAlbumID {
            backgroundAlbumID = selectedAlbumID
            Task { await feed(id: selectedAlbumID, duration: 0.8) }
        }
    }

    // MARK: 没播放时随机专辑作背景
    /// 入口：首页首次出现且 Cover Flow 无中心专辑时随机一次，
    /// 不打扰现有 UI；也可由后续入口直接调用。
    func randomBackgroundOnce() {
        guard !didRandomBackground, !isPlaying else { return }
        didRandomBackground = true
        randomBackground()
    }

    func randomBackground() {
        guard !isBackgroundLocked, !isPlaying else { return }
        // 随机海报来源：全专辑库真实封面（不只轮播 20 张），
        // 避开上次随机与当前背景，保证每次进首页换一张。
        let lastRandom = UserDefaults.standard.string(forKey: Self.lastRandomKey)
        let pool = MusicStore.shared.albums.isEmpty ? albums : MusicStore.shared.albums
        var candidates = pool.filter {
            $0.cover != nil && $0.id != backgroundAlbumID && $0.id != lastRandom
        }
        if candidates.isEmpty {
            candidates = pool.filter { $0.cover != nil && $0.id != backgroundAlbumID }
        }
        guard let album = candidates.randomElement() else { return }
        UserDefaults.standard.set(album.id, forKey: Self.lastRandomKey)
        randomInitialActive = true
        userBrowsedSinceRandom = false
        backgroundAlbumID = album.id
        Task { await feed(id: album.id, cover: album.cover, duration: 0.8) }
    }

    /// 每次进首页调用：未播放才随机海报换背景，播放中保持锁定不随机。
    func randomPosterOnEntry() {
        guard !isPlaying, !isBackgroundLocked else { return }
        randomBackground()
    }

    /// 返回首页 / 播放器收起：恢复当前背景专辑（锁定中是播放专辑，
    /// 否则中心选中专辑），引擎内同封面不重播。
    func restoreBackground() {
        randomInitialActive = false
        userBrowsedSinceRandom = false
        let id = isBackgroundLocked ? (playingAlbumID ?? backgroundAlbumID)
                                    : (selectedAlbumID ?? backgroundAlbumID)
        guard let id else { return }
        backgroundAlbumID = id
        Task { await feed(id: id, duration: 0.8, force: true) }
    }

    /// 591 Cover Flow 预热：轮播封面提前解码 + 取色模糊进引擎缓存，
    /// 滑动中卡片不现解码、Preview 有缓存色、Commit 不现处理。
    /// 658 收窄：只预热中心 ±5（与 flow 缓存 11 张对齐，原 20 张 hero
    /// 档互相挤出缓存滑回重解码），走 768 flow 档；串行 + 每张让一帧，
    /// 调用方延迟启动，预热不与进页/滑动抢 CPU。中心变化后调用方
    /// 防抖再预热新中心 ±5，远卡滑到时按需 utility 解码。
    func warmFlow591(_ flow: [MusicAlbum]) async {
        let center = flow.firstIndex { $0.id == selectedAlbumID } ?? 0
        let ordered = flow.enumerated()
            .filter { abs($0.offset - center) <= 5 }
            .sorted { abs($0.offset - center) < abs($1.offset - center) }
            .map(\.element)
        for album in ordered {
            if Task.isCancelled { return }
            if let cover = album.cover, !cover.isEmpty {
                _ = await ArtworkManager.shared.image(cover, .flow)
            }
            if Task.isCancelled { return }
            if let source = ArtworkSource.fromCover(album.cover) {
                await coordinator.warm591(source: source)
            }
            await Task.yield()   // 658 预热降级：每张之间让出，不连占
        }
    }

    private func feed(id: String, cover: String? = nil,
                      duration: Double, force: Bool = false) async {
        let resolved = cover ?? albums.first { $0.id == id }?.cover
            ?? MusicStore.shared.album(id)?.cover
        if let source = ArtworkSource.fromCover(resolved) {
            await coordinator.updateCenterArtwork(
                id: id, source: source, force: force, duration: duration)
        } else {
            coordinator.clearCenterArtwork()
        }
    }
}
