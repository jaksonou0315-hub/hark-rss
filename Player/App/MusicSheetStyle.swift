import SwiftUI

// MusicSheetStyle.swift —— 音乐所有底部弹窗共用（A 玻璃底）
// 787 音乐 / 788 有声书底部弹窗批量换此套（用户代码原样数值）；
// 电台/播客/电子书/漫画弹窗不在范围，不共用此标记。

extension View {
    /// 弹窗本身：用系统液态玻璃，不设 presentationBackground
    func musicSheetGlass() -> some View {
        self
            .presentationCornerRadius(38)
            .presentationDragIndicator(.visible)
            .preferredColorScheme(.dark)   // 849 白字玻璃钉深色呈现，白页上不浅底白字
    }

    /// 弹窗里的分组卡片：白 7.5%，无描边
    func sheetGroupGlass(radius: CGFloat = 22) -> some View {
        self.background(.white.opacity(0.075),
                        in: .rect(cornerRadius: radius, style: .continuous))
    }

    /// 弹窗里的小图标方块（如顶部音符）
    func sheetIconTile(size: CGFloat = 50) -> some View {
        self.frame(width: size, height: size)
            .background(.white.opacity(0.12),
                        in: .rect(cornerRadius: 12, style: .continuous))
    }
}

/// 分组内分割线：白 10%，左侧让出图标
struct SheetDivider: View {
    var inset: CGFloat = 52
    var body: some View {
        Rectangle().fill(.white.opacity(0.10))
            .frame(height: 0.5)
            .padding(.leading, inset)
    }
}

// 787 共用组件据此切玻璃分支（MusicSheet552 glass787 / 直挂弹窗注入）；
// 默认 false，电台/电子书等共用 MusicSheet552 的弹窗原样不变。
private struct SheetGlass787Key: EnvironmentKey {
    static let defaultValue = false
}

extension EnvironmentValues {
    var isSheetGlass787: Bool {
        get { self[SheetGlass787Key.self] }
        set { self[SheetGlass787Key.self] = newValue }
    }
}
