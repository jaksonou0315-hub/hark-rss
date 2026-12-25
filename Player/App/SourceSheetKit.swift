import SwiftUI

// 831 所有「添加来源 / 网盘 / 服务器表单」弹窗共用（用户 SourceSheetKit 原样数值）。
// 适配两处：① SheetDivider 与 787 音乐弹窗同名，改名 SourceSheetDivider831；
// ② 整页壳挂字号锁定 dynamicTypeSize(.large)（长期规则），取消钮可禁用（保存中防关表单）。

enum SourceSheetMetrics {
    static let side: CGFloat = 20
    static let headerH: CGFloat = 44
    static let groupRadius: CGFloat = 24
    static let fieldH: CGFloat = 56
    static let sectionGap: CGFloat = 28
    static let fill = Color.primary.opacity(0.045)
}

// MARK: - 整页壳

struct SourceSheet<Content: View>: View {
    let title: String
    var cancelTitle = "取消"
    var cancelEnabled = true
    var saveTitle: String? = nil
    var saveEnabled = true
    var onCancel: () -> Void
    var onSave: () -> Void = {}
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) {
            ZStack {
                Text(title)
                    .font(.system(size: 17, weight: .bold))
                    .lineLimit(1)
                    .padding(.horizontal, 96)
                HStack {
                    SheetCapsuleButton(title: cancelTitle, action: onCancel)
                        .disabled(!cancelEnabled)
                        .opacity(cancelEnabled ? 1 : 0.4)
                    Spacer()
                    if let saveTitle {
                        SheetCapsuleButton(title: saveTitle, prominent: true, action: onSave)
                            .disabled(!saveEnabled)
                            .opacity(saveEnabled ? 1 : 0.4)
                    }
                }
            }
            .frame(height: SourceSheetMetrics.headerH)
            .padding(.horizontal, 16)
            .padding(.top, 16)
            .padding(.bottom, 12)

            ScrollView {
                VStack(alignment: .leading, spacing: SourceSheetMetrics.sectionGap) {
                    content()
                }
                .padding(.horizontal, SourceSheetMetrics.side)
                .padding(.top, 8)
                .padding(.bottom, 32)
            }
            .scrollDismissesKeyboard(.interactively)
            .scrollIndicators(.hidden)
        }
        .presentationDragIndicator(.visible)
        .presentationCornerRadius(38)
        // 843 浅底深字玻璃：831 壳原先不设呈现底，系统玻璃底跟随呈现页
        // 深浅（深色页上是深底），而添加来源又强制浅色字 → 深底黑字看不清。
        // 共用壳一处钉死：浅色环境（primary/secondary 恒深字）+ 浅玻璃呈现底，
        // 覆盖全部 SourceSheet 调用（添加来源/连接网盘/来源表单/扫码/直播源/WebDAV）。
        .environment(\.colorScheme, .light)
        .presentationBackground { SourceSheetGlass843() }
        .dynamicTypeSize(.large)   // 831 字号锁定不跟系统文字大小变
    }
}

/// 843 来源弹窗浅玻璃底：白衬托住深字，玻璃在内容之后不盖字。
/// iOS 26 真 Liquid Glass clear + 白 72% 衬（深色页上仍是浅底）；
/// 旧系统 ultraThinMaterial + 白 55% 衬。
private struct SourceSheetGlass843: View {
    var body: some View {
        if #available(iOS 26.0, *) {
            Color.white.opacity(0.72)
                .glassEffect(.clear, in: Rectangle())
                .ignoresSafeArea()
        } else {
            Rectangle()
                .fill(.ultraThinMaterial)
                .overlay(Color.white.opacity(0.55))
                .environment(\.colorScheme, .light)
                .ignoresSafeArea()
        }
    }
}

// MARK: - 顶栏胶囊按钮（取消 / 保存）

struct SheetCapsuleButton: View {
    let title: String
    var prominent = false
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            Text(title)
                .font(.system(size: 17, weight: prominent ? .bold : .semibold))
                .foregroundStyle(.primary)
                .padding(.horizontal, 20)
                .frame(height: 44)
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
        .modifier(SheetCapsuleGlass())
    }
}

private struct SheetCapsuleGlass: ViewModifier {
    func body(content: Content) -> some View {
        if #available(iOS 26.0, *) {
            content.glassEffect(.regular.interactive(), in: Capsule())
        } else {
            content
                .background(.ultraThinMaterial, in: Capsule())
                .overlay(Capsule().strokeBorder(.black.opacity(0.06), lineWidth: 0.5))
        }
    }
}

// MARK: - 分组

struct SheetSection<Content: View>: View {
    var title: String? = nil
    var note: String? = nil
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(alignment: .leading, spacing: 10) {
            if let title {
                Text(title)
                    .font(.system(size: 15, weight: .semibold))
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, 12)
            }
            content()
            if let note {
                Text(note)
                    .font(.system(size: 13))
                    .foregroundStyle(.secondary)
                    .fixedSize(horizontal: false, vertical: true)
                    .padding(.horizontal, 12)
            }
        }
    }
}

// MARK: - 圆角组 + 分割线

struct SheetGroup<Content: View>: View {
    @ViewBuilder var content: () -> Content

    var body: some View {
        VStack(spacing: 0) { content() }
            .background(
                RoundedRectangle(cornerRadius: SourceSheetMetrics.groupRadius, style: .continuous)
                    .fill(SourceSheetMetrics.fill)
            )
    }
}

struct SourceSheetDivider831: View {
    var leading: CGFloat = SourceSheetMetrics.side
    var body: some View {
        Rectangle()
            .fill(Color.primary.opacity(0.08))
            .frame(height: 0.5)
            .padding(.leading, leading)
            .padding(.trailing, SourceSheetMetrics.side)
    }
}

// MARK: - 输入字段

struct SheetField: View {
    let placeholder: String
    @Binding var text: String
    var secure = false
    var keyboard: UIKeyboardType = .default

    var body: some View {
        Group {
            if secure {
                SecureField(placeholder, text: $text).tint(.textSelection833)
            } else {
                TextField(placeholder, text: $text).tint(.textSelection833)
                    .keyboardType(keyboard)
            }
        }
        .font(.system(size: 17))
        .textInputAutocapitalization(.never)
        .autocorrectionDisabled()
        .padding(.horizontal, SourceSheetMetrics.side)
        .frame(height: SourceSheetMetrics.fieldH)
    }
}

// MARK: - 开关行

struct SheetToggleRow: View {
    let title: String
    @Binding var isOn: Bool

    var body: some View {
        Toggle(title, isOn: $isOn)
            .font(.system(size: 17))
            .tint(Color(white: 0.1))
            .padding(.horizontal, SourceSheetMetrics.side)
            .frame(height: SourceSheetMetrics.fieldH)
    }
}

// MARK: - 操作行

struct SheetActionRow: View {
    let title: String
    var systemImage: String? = nil
    var value: String? = nil
    var chevron = true
    var tint: Color = .primary
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 14) {
                if let systemImage {
                    Image(systemName: systemImage)
                        .font(.system(size: 20))
                        .frame(width: 28)
                }
                Text(title)
                    .font(.system(size: 17))
                    .lineLimit(1)
                Spacer()
                if let value {
                    Text(value).foregroundStyle(.secondary)
                }
                if chevron {
                    Image(systemName: "chevron.right")
                        .font(.system(size: 14, weight: .semibold))
                        .foregroundStyle(.tertiary)
                }
            }
            .foregroundStyle(tint)
            .padding(.horizontal, SourceSheetMetrics.side)
            .frame(height: SourceSheetMetrics.fieldH)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}

// MARK: - 来源行（添加来源列表）

struct SourcePickRow: View {
    let title: String
    let subtitle: String
    let systemImage: String
    let tint: Color
    var badge831: String? = nil   // 831 已添加等状态徽标（无则原样）
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            HStack(spacing: 16) {
                Image(systemName: systemImage)
                    .font(.system(size: 20, weight: .semibold))
                    .foregroundStyle(.white)
                    .frame(width: 44, height: 44)
                    .background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(tint.gradient))
                VStack(alignment: .leading, spacing: 3) {
                    Text(title)
                        .font(.system(size: 17, weight: .semibold))
                        .foregroundStyle(.primary)
                    Text(subtitle)
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                if let badge831 {
                    Text(badge831)
                        .font(.system(size: 12, weight: .medium))
                        .foregroundStyle(.primary.opacity(0.6))
                        .padding(.horizontal, 8).padding(.vertical, 3)
                        .background(Capsule().fill(Color.primary.opacity(0.1)))
                }
                Image(systemName: "chevron.right")
                    .font(.system(size: 14, weight: .semibold))
                    .foregroundStyle(.tertiary)
            }
            .padding(.horizontal, 16)
            .frame(height: 72)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
