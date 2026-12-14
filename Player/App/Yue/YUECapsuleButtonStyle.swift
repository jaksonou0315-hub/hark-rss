import SwiftUI

// 1.23.258：阅通道所有胶囊按钮统一尺寸 —— 高 44pt、字号 17 semibold、左右内边距 22；
// 主按钮（详情页「开始阅读 / 继续阅读」）固定宽 160；圆形图标钮（返回、＋）44×44。
enum YUECapsuleMetrics {
    static let height: CGFloat = 44
    static let hPadding: CGFloat = 22
    static let primaryWidth: CGFloat = 160
    static let circle: CGFloat = 44
    static let font = Font.system(size: 17, weight: .semibold)
}

struct YUECapsuleButtonStyle: ButtonStyle {
    enum Width {
        case hug                 // 文字宽 + 左右各 22
        case fixed(CGFloat)      // 固定宽（主按钮用 YUECapsuleMetrics.primaryWidth）
        case fill                // 撑满可用宽度（阅读器「下一章」）
    }

    var fill: Color
    var foreground: Color
    var width: Width = .hug
    var stroke: Color? = nil
    /// true：底色用 Liquid Glass（iOS 26）/ 毛玻璃（旧系统），fill 作为染色
    var glass: Bool = false

    func makeBody(configuration: Configuration) -> some View {
        sized(configuration.label
            .font(YUECapsuleMetrics.font)
            .foregroundStyle(foreground)
            .lineLimit(1)
            .minimumScaleFactor(0.8))
            .background { background }
            .overlay {
                if let stroke { Capsule().stroke(stroke, lineWidth: 1) }
            }
            .contentShape(Capsule())
            .opacity(configuration.isPressed ? 0.75 : 1)
            .scaleEffect(configuration.isPressed ? 0.97 : 1)
            .animation(.easeOut(duration: 0.12), value: configuration.isPressed)
    }

    @ViewBuilder private func sized<V: View>(_ v: V) -> some View {
        switch width {
        case .hug:
            v.fixedSize(horizontal: true, vertical: false)
                .padding(.horizontal, YUECapsuleMetrics.hPadding)
                .frame(height: YUECapsuleMetrics.height)
        case .fixed(let w):
            v.padding(.horizontal, 12)
                .frame(width: w, height: YUECapsuleMetrics.height)
        case .fill:
            v.padding(.horizontal, YUECapsuleMetrics.hPadding)
                .frame(maxWidth: .infinity, minHeight: YUECapsuleMetrics.height, maxHeight: YUECapsuleMetrics.height)
        }
    }

    @ViewBuilder private var background: some View {
        if glass {
            Color.clear.glass(in: Capsule(), tint: fill)
        } else {
            Capsule().fill(fill)
        }
    }
}

/// 44×44 圆形图标钮（详情页返回、书库「＋」），玻璃底
struct YUECircleIcon: View {
    let systemName: String
    var foreground: Color = .primary
    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(foreground)
            .frame(width: YUECapsuleMetrics.circle, height: YUECapsuleMetrics.circle)
            .glass(in: Circle())
            .contentShape(Circle())
    }
}
