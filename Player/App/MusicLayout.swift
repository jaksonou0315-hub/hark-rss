import SwiftUI

// 1.23.275 音乐通道 iPad 适配的小工具（只给音乐页面用）
// - 不按 idiom 判断：看 horizontalSizeClass + 实际量到的内容宽度，分屏 / 台前调度改窗口大小时跟着变
// - MusicWidthProbe：量自己这块的宽度，写进环境 \.musicWidth，里面的格子 / 两栏布局读它
// - 手机（compact）上所有结果和原来一样：一行三列、单栏、不限宽

private struct MusicWidthKey: EnvironmentKey { static let defaultValue: CGFloat = 0 }

extension EnvironmentValues {
    /// 音乐页内容区的实际宽度（0 = 还没量到）
    var musicWidth: CGFloat {
        get { self[MusicWidthKey.self] }
        set { self[MusicWidthKey.self] = newValue }
    }
}

enum MusicLayout {
    /// 内容区最大宽度（iPad 全屏时居中，不铺满到很长的行）
    static let maxContent: CGFloat = 1100

    /// regular 且内容宽 ≥ 700：主页排行 / 最近添加并排、专辑 / 歌手详情左右两栏
    static func wide(_ width: CGFloat, _ size: UserInterfaceSizeClass?) -> Bool {
        size == .regular && width >= 700
    }

    /// 专辑 / 歌手 / 书格子：手机一行三张（原样）；宽度 ≥ 560 改自适应列（越宽列越多）
    static func gridColumns(_ width: CGFloat, _ size: UserInterfaceSizeClass?) -> [GridItem] {
        if size == .regular && width >= 560 {
            let minW: CGFloat = width >= 1000 ? 170 : 150
            return [GridItem(.adaptive(minimum: minW), spacing: 16)]
        }
        if width == 0 && size == .regular {
            return [GridItem(.adaptive(minimum: 150), spacing: 16)]     // 还没量到：沿用原来的 iPad 列
        }
        return Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)
    }
}

extension MusicLayout {
    /// 圆头像歌手格子（1.23.302）：手机一行四个、头像总直径约 82（1.23.335 厚玻璃环约占 12%、内径约 62，
    /// 与主页「常听艺术家」同款、只是按 4 列收小）；iPad regular 宽 ≥ 560 按宽度多列，内径 ≤ 76
    @MainActor static func artistGrid(_ width: CGFloat, _ size: UserInterfaceSizeClass?, phoneInset: CGFloat) -> (cols: [GridItem], side: CGFloat) {
        if size == .regular && width >= 560 {
            let n: Int = max(4, Int((width + 12) / 100))
            let side: CGFloat = min(76, floor((width - 12 * CGFloat(n - 1)) / CGFloat(n)) - 8)
            return (Array(repeating: GridItem(.flexible(), spacing: 12), count: n), max(56, side))
        }
        let w: CGFloat = width > 0 ? width : Device.windowSize.width - phoneInset
        let side: CGFloat = min(76, floor((w - 30) / 4) - 8)
        return (Array(repeating: GridItem(.flexible(), spacing: 10), count: 4), max(56, side))
    }

    /// 列表页在 iPad 很宽时被 MusicReadableMargins 限到 1000：按限宽后的宽度排
    static func readable(_ width: CGFloat, _ size: UserInterfaceSizeClass?) -> CGFloat {
        size == .regular ? min(width, 1000) : width
    }

    /// MV 格子：手机两列（原样）；iPad 宽 ≥ 560 自适应（每张 ≥ 260 宽，仍 16:9）
    static func mvColumns(_ width: CGFloat, _ size: UserInterfaceSizeClass?) -> [GridItem] {
        if size == .regular && width >= 560 {
            return [GridItem(.adaptive(minimum: 260), spacing: 14, alignment: .top)]
        }
        return [GridItem(.flexible(), spacing: 14), GridItem(.flexible(), spacing: 14)]
    }
}

/// 量这块的宽度写进环境
struct MusicWidthProbe: ViewModifier {
    @State private var width: CGFloat = 0

    func body(content: Content) -> some View {
        content
            .environment(\.musicWidth, width)
            .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { w in
                if abs(w - width) > 0.5 { width = w }
            }
    }
}

/// iPad 宽屏：内容限宽居中；手机 / 窄窗口不变
struct MusicReadableWidth: ViewModifier {
    var max: CGFloat = MusicLayout.maxContent
    @Environment(\.horizontalSizeClass) private var hSize

    @ViewBuilder func body(content: Content) -> some View {
        if hSize == .regular {
            content.frame(maxWidth: max).frame(maxWidth: .infinity)
        } else {
            content
        }
    }
}

extension View {
    func musicWidthProbe() -> some View { modifier(MusicWidthProbe()) }
    func musicReadable(_ max: CGFloat = MusicLayout.maxContent) -> some View { modifier(MusicReadableWidth(max: max)) }
}

/// 列表 / 网格页在 iPad 很宽时（内容宽 > 1000）左右加滚动内容边距，内容不超过 1000 宽、居中；
/// 背景不受影响（只改 scroll content 的边距）。手机 / 窄窗口什么都不做（不设 0，免得改掉系统默认边距）
struct MusicReadableMargins: ViewModifier {
    var on = true
    @Environment(\.musicWidth) private var w
    @Environment(\.horizontalSizeClass) private var hSize

    @ViewBuilder func body(content: Content) -> some View {
        let limit: CGFloat = 1000
        let extra: CGFloat = (on && hSize == .regular && w > limit) ? floor((w - limit) / 2) : 0
        if extra > 0 {
            content.contentMargins(.horizontal, extra, for: .scrollContent)
        } else {
            content
        }
    }
}
