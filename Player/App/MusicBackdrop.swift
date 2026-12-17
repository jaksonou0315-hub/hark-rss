import SwiftUI

/// 音乐 / 电台 / 播客 / 电子书页面的背景风格键（设置里的风格选择器已取消，
/// 只保留迁移写入的键值；背景本体见 VideoBackdrop / MusicBackdrop）
enum MusicBGStyle: String {
    case random
    static let key = "music.bgStyle"
}

/// 影视背景 = 动态 Mesh（VideoBackdrop），音乐列表页 = 深蓝紫静态背景（MusicBackdrop）；
/// 随机封面键供顶部渐隐取色（MusicView posterTopFade 用 albumCover）
@MainActor enum RandomBG {
    private static var cover: String?
    static func migrate() {
        let d = UserDefaults.standard
        guard !d.bool(forKey: "bg.random.mig") else { return }
        d.set(true, forKey: "bg.random.mig")
        d.set(MusicBGStyle.random.rawValue, forKey: "video.bgStyle")
        d.set(MusicBGStyle.random.rawValue, forKey: MusicBGStyle.key)
    }
    static func albumCover() -> String? {
        if cover == nil { cover = MusicStore.shared.albums.compactMap(\.cover).randomElement() }
        return cover
    }
}

/// 影视页面背景：全 App 统一动态 Mesh（不再观察播放器/片库，Mesh 自己管状态）
struct VideoBackdrop: View {
    init() { RandomBG.migrate() }
    var body: some View { TimeMeshBackground() }
}

/// 静态深蓝紫背景（海军蓝→深紫底 + 粉紫/荧光粉/电光蓝固定光晕，不跑动画）：
/// 1.23.348 起只做根垫底 / 有声书 / 刮削编辑等 sheet / 播放队列；音乐浏览页
/// 统一走 MusicUnifiedBackdrop（主页镜面 cover + 极光静态版）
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
