import SwiftUI

/// 音乐 / 电台 / 播客 / 电子书页面的背景风格键（设置里的风格选择器已取消，
/// 只保留迁移写入的键值；背景本体见 VideoBackdrop / MusicBackdrop）
enum MusicBGStyle: String {
    case random
    static let key = "music.bgStyle"
}

/// 1.23.447 影视/音乐背景统一中性深海军蓝；随机封面取色已撤，albumCover 恒 nil（API 兼容）
@MainActor enum RandomBG {
    static func migrate() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: "bg.random.mig") else { return }
        d.set(true, forKey: "bg.random.mig")
        d.set(MusicBGStyle.random.rawValue, forKey: "video.bgStyle")
        d.set(MusicBGStyle.random.rawValue, forKey: MusicBGStyle.key)
    }
    static func albumCover() -> String? { nil }
}

/// 影视页面背景兜底（1001）：无海报/引擎无帧时中性深灰→近黑渐变，
/// 不再海军蓝（原 TimeMeshBackground/MusicNavyBackdrop，音乐等其他
/// 通道不走这里、不受影响）。主页/详情/品牌/分类页与 942 五 sheet
/// 全经 VideoSharedBackdrop565/VideoPosterBackdrop566 露这一层。
struct VideoBackdrop: View {
    init() { RandomBG.migrate() }
    var body: some View {
        NeutralGray1001.gradient
            .ignoresSafeArea()
            .allowsHitTesting(false)
            .accessibilityHidden(true)
    }
}

/// 1.23.447 静态中性深海军蓝背景：根垫底 / sheet / 播放队列与音乐浏览页统一
struct MusicBackdrop: View {
    init() { RandomBG.migrate() }
    var body: some View { MusicArtistListBackdrop() }
}

/// 磨砂玻璃卡片底
extension View {
    func glassCard(_ r: CGFloat = 20) -> some View {
        background { GlassPane(shape: RoundedRectangle(cornerRadius: r, style: .continuous)) }
    }
}
