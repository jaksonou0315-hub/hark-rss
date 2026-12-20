import SwiftUI

/// 首页专用协调器（1.23.498）：不处理图片，只判断 Cover Flow
/// 中心专辑是否发生变化，变了才调用统一引擎
/// CinematicArtworkBackgroundEngine。不开发第二套背景系统。
@MainActor
final class HomeArtworkCoordinator: ObservableObject {

    private let engine: CinematicArtworkBackgroundEngine
    private var currentArtworkID: String?

    init(engine: CinematicArtworkBackgroundEngine) {
        self.engine = engine
    }

    /// 中心专辑变化时更新背景；没变化不重复加载。
    /// force 用于返回首页 / 播放器收起恢复中心背景：
    /// 期间引擎可能已被专辑页 / 播放器换成别的封面，
    /// 此时绕过本层去重（引擎内部仍按来源去重，同封面不重播）。
    /// Preview：拖动中只更新预览颜色，不占中心 id、不切背景图片，
    /// 吸附 Commit 还能正常触发。
    func previewCenterArtwork(source: ArtworkSource) async {
        await engine.previewArtwork(source)
    }

    func clearPreview() { engine.clearPreview() }

    /// 591 预热取色+模糊进引擎缓存（不切背景）：滑动 Preview 才有色可叠，
    /// Commit 也不用现处理现等，背景跟随中心卡不滞后跳变。
    func warm591(source: ArtworkSource) async {
        await engine.warmArtwork(source)
    }

    /// Commit：吸附完成后才正式更新背景封面交叉淡入。
    func updateCenterArtwork(id: String, source: ArtworkSource,
                             force: Bool = false,
                             duration: Double = 0.8) async {
        guard force || currentArtworkID != id else {
            engine.clearPreview()
            return
        }
        currentArtworkID = id
        await engine.setArtwork(source, duration: duration)
    }

    /// 中心专辑无封面：清背景不留上一张，并重置 id，
    /// 之后滑到有封面的中心专辑能正常触发。
    func clearCenterArtwork() {
        currentArtworkID = nil
        engine.clear() // 含预览色层清除
    }
}
