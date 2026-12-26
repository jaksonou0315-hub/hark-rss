import SwiftUI

// 886 专辑类型胶囊标（用户代码包）：标题后缀拆类型，普通专辑无标。
// 只影响显示，不改数据。字号锁定：caption=12、title2=22 等值写死。

enum ReleaseType886 {
    case album, ep, single, live

    var badgeText: String? {
        switch self {
        case .album: return nil
        case .ep: return "EP"
        case .single: return "单曲"
        case .live: return "LIVE"
        }
    }

    static func parse(_ rawTitle: String) -> (title: String, type: ReleaseType886) {
        let rules: [(String, ReleaseType886)] = [
            (" - EP", .ep),
            (" - Single", .single),
            (" - 单曲", .single),
            (" (Live)", .live),
            (" - Live", .live),
        ]
        for (suffix, type) in rules where rawTitle.hasSuffix(suffix) {
            let clean = String(rawTitle.dropLast(suffix.count))
            if !clean.isEmpty { return (clean, type) }
        }
        return (rawTitle, .album)
    }

    /// 只要干净标题处（顶栏小标题、弹窗头等字符串参数）
    static func clean(_ rawTitle: String) -> String { parse(rawTitle).title }
}

struct ReleaseBadge886: View {
    let text: String
    var tint: Color = Color.primary.opacity(0.6)   // 886 明暗随 primary 翻，深色封面页可读

    var body: some View {
        Text(text)
            .font(.system(size: 12, weight: .semibold))   // caption 锁定等值
            .foregroundStyle(tint)
            // 887 字在框内垂直居中：Text 行盒含基线下行距，上下等 padding 时
            // 字形偏下约 1.5pt（886 预览实测上空下贴）。总高不变，改上0下2
            // 再上移 0.5，字形中心对齐框中心；外观仍 h5/v1 口径。
            .offset(y: -0.5)
            .padding(.horizontal, 5)
            .padding(.top, 0)
            .padding(.bottom, 2)
            .overlay(
                RoundedRectangle(cornerRadius: 4, style: .continuous)
                    .strokeBorder(tint, lineWidth: 1)
            )
            .accessibilityLabel(text)
    }
}

/// 专辑标题 + 类型标。各页传原字号字重，版式不变；标恒 12 号。
struct AlbumTitle886: View {
    let rawTitle: String
    var size: CGFloat = 22          // title2 锁定等值（专辑页大标题）
    var weight: Font.Weight = .heavy
    var tint: Color? = nil          // nil=随环境 primary
    var badgeTint: Color? = nil
    var alignment: HorizontalAlignment = .leading
    var lineLimit: Int = 1
    var minScale: CGFloat? = nil

    var body: some View {
        let parsed = ReleaseType886.parse(rawTitle.isEmpty ? "未知专辑" : rawTitle)
        HStack(alignment: .center, spacing: 6) {
            titleText(parsed.title)
            if let badge = parsed.type.badgeText {
                ReleaseBadge886(text: badge, tint: badgeTint ?? Color.primary.opacity(0.6))
                    .fixedSize()
            }
        }
        .frame(maxWidth: alignment == .center ? .infinity : nil,
               alignment: alignment == .center ? .center : .leading)
    }

    @ViewBuilder private func titleText(_ s: String) -> some View {
        let t = Text(s)
            .font(.system(size: size, weight: weight))
            .lineLimit(lineLimit)
            .truncationMode(.tail)
            .multilineTextAlignment(alignment == .center ? .center : .leading)
        if let tint {
            if let minScale { t.foregroundStyle(tint).minimumScaleFactor(minScale) }
            else { t.foregroundStyle(tint) }
        } else if let minScale {
            t.minimumScaleFactor(minScale)
        } else {
            t
        }
    }
}
