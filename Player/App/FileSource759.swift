import SwiftUI

// 1.23.759 文件源主页按用户 FileSourceView 布局，只换 body 呈现；
// 1.23.761 按用户白底版 FileSourceView 数值精修配色/光晕/分段（见下）。
// 数据/添加网盘/收藏/长按逻辑全保留原有。
// 390 设计宽走 S750 等比缩放，字号锁定 dynamicTypeSize(.large) 由主页挂。
enum SourceInk759 {
    // 761 白底版原值
    static let card = Color(red: 246/255, green: 246/255, blue: 249/255)
    static let cardLine = Color.black.opacity(0.06)
    static let divider = Color.black.opacity(0.07)
    static let primary = Color.black.opacity(0.9)
    static let secondary = Color.black.opacity(0.55)
    static let tertiary = Color.black.opacity(0.35)
    static let star = Color(red: 245/255, green: 183/255, blue: 0/255)
    static let link = Color(red: 52/255, green: 168/255, blue: 83/255)
    static let segTrack = Color.black.opacity(0.05)
    static let header = Color.black.opacity(0.55)   // 766 原 SourceInk759.header 并入
    static let radius: CGFloat = 18
    static let inset: CGFloat = 20
    /// 761 顶部分段淡光晕色：影视蓝 / 音乐紫 / 阅读琥珀（section 0/1/2）
    static func glow759(_ section: Int) -> Color {
        switch section {
        case 1: return Color(red: 138/255, green: 92/255, blue: 240/255)
        case 2: return Color(red: 217/255, green: 154/255, blue: 61/255)
        default: return Color(red: 61/255, green: 123/255, blue: 217/255)
        }
    }
}

/// 761 网盘文件夹图标色（用户 DriveTint 原值，其余网盘沿用 kind.tint）
func driveTint761(_ kind: SourceKind) -> Color {
    switch kind {
    case .guangya: return Color(red: 230/255, green: 170/255, blue: 0/255)
    case .pan115: return Color(red: 91/255, green: 184/255, blue: 245/255)
    case .pan123: return Color(red: 127/255, green: 140/255, blue: 255/255)
    default: return kind.tint
    }
}

/// 761 文件源主页背景：白底 + 顶部跟着分段变色的淡光晕（径向 0.12、中心右上、高 520）
struct SourceHomeBackground761: View {
    let section: Int
    var body: some View {
        ZStack(alignment: .top) {
            Color.white
            RadialGradient(colors: [SourceInk759.glow759(section).opacity(0.12), .clear],
                           center: UnitPoint(x: 0.8, y: 0.0),
                           startRadius: 0, endRadius: S750(380))
                .frame(height: S750(520))
        }
        .ignoresSafeArea()
        .allowsHitTesting(false)
        .animation(.easeInOut(duration: 0.25), value: section)
    }
}

struct SourceSectionHeader759: View {
    let title: String
    let count: Int
    var body: some View {
        HStack(spacing: S750(6)) {
            Image(systemName: "externaldrive").font(.system(size: S750(12), weight: .semibold))
            Text(title).font(.system(size: S750(13), weight: .semibold))
            Text("· \(count)").font(.system(size: S750(13))).foregroundStyle(SourceInk759.tertiary)
        }
        .foregroundStyle(SourceInk759.secondary)
        .padding(.horizontal, S750(24))
        .padding(.top, S750(24))
        .padding(.bottom, S750(10))
    }
}

struct SourceCard759<Content: View>: View {
    @ViewBuilder var content: Content
    var body: some View {
        VStack(spacing: 0) { content }
            .background(SourceInk759.card, in: RoundedRectangle(cornerRadius: S750(18), style: .continuous))
            .overlay(RoundedRectangle(cornerRadius: S750(18), style: .continuous)
                .strokeBorder(SourceInk759.cardLine, lineWidth: 1))
            .padding(.horizontal, S750(20))
    }
}

struct SourceIconTile759: View {
    let symbol: String
    let tint: Color
    var size: CGFloat = 36
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: S750(size * 0.42), weight: .semibold))
            .foregroundStyle(tint)
            .frame(width: S750(size), height: S750(size))
            .background(tint.opacity(0.14), in: RoundedRectangle(cornerRadius: S750(size * 0.3), style: .continuous))
    }
}

struct SourceRowText759: View {
    let title: String
    let subtitle: String
    var body: some View {
        VStack(alignment: .leading, spacing: S750(3)) {
            Text(title).font(.system(size: S750(15), weight: .semibold))
                .foregroundStyle(SourceInk759.primary).lineLimit(1)
            Text(subtitle).font(.system(size: S750(12.5)).monospacedDigit())
                .foregroundStyle(SourceInk759.secondary).lineLimit(1).truncationMode(.middle)
        }
    }
}

struct SourceStar759: View {
    var body: some View {
        Image(systemName: "star.fill")
            .font(.system(size: S750(15), weight: .medium))
            .foregroundStyle(SourceInk759.star)
            .frame(width: S750(32), height: S750(32))
            .contentShape(Rectangle())
    }
}

struct SourceDivider759: View {
    var body: some View {
        SourceInk759.divider.frame(height: 1).padding(.leading, S750(64))
    }
}

// 1.23.760 SourcesView 子页白底统一共用件（与 759 主页同一套卡片/配色）：
// sourcePage759 整页白底+浅色+字号锁定；sourceRows759 List/Form 行浅灰卡+细分隔线。
extension View {
    func sourcePage759() -> some View {
        scrollContentBackground(.hidden)
            .background { Color.white.ignoresSafeArea() }
            .environment(\.colorScheme, .light)
            .environment(\.isWhitePage758, true)   // 给 glassRows 认：这是白底页
            .tint(.black)   // 808 显式黑，同 whitePage758（primary 工具栏解析成白）
            .preferredColorScheme(.light)
            .toolbarColorScheme(.light, for: .navigationBar, .tabBar)
            .dynamicTypeSize(.large)   // 字号锁定不跟系统文字大小变
    }
    func sourceRows759() -> some View {
        listRowBackground(SourceInk759.card)
            .listRowSeparatorTint(SourceInk759.divider)
    }
}
