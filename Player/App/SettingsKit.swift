import SwiftUI

// 783 设置页共用组件（按用户 SettingsKit 代码；glassEffect 适配全应用 glass() 清玻璃，字号锁定）
enum SettingsMetrics {
    static let titleSize: CGFloat = 15   // 842 缩小
    static let valueSize: CGFloat = 14
    static let subtitleSize: CGFloat = 11.5
    static let headerSize: CGFloat = 12.5
    static let footerSize: CGFloat = 12.5
    static let pageTitleSize: CGFloat = 17
    static let largeTitleSize: CGFloat = 28
    static let rowHeight: CGFloat = 50
    static let rowHeightWithSubtitle: CGFloat = 56
    static let iconSize: CGFloat = 28
    static let cardRadius: CGFloat = 22
    static let hPadding: CGFloat = 20   // 842 卡片离边20
    static let bottomInset: CGFloat = 190   // 822 避迷你条+底栏：迷你条顶距屏底约139，系统栏随大字号变高，170 余量不足
    static let cardFill = Color(.secondarySystemBackground)
}

struct SettingsIcon: View {
    let symbol: String
    let color: Color
    @Environment(\.colorScheme) private var scheme818
    /// 818 810 压黑 32% 时黄色块白图标对比仅约 3.25（深色约 3.05），未达 4.5；
    /// 按底色亮度自适应加深：从 32% 起逐档加到白图标对比 ≥4.6 为止（黄约 47%），
    /// 其余颜色维持原 32% 不连带变深。共享 accent 色块同理只加深图标块本身。
    private var darken818: Double {
        let trait = UITraitCollection(userInterfaceStyle: scheme818 == .dark ? .dark : .light)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        guard UIColor(color).resolvedColor(with: trait).getRed(&r, green: &g, blue: &b, alpha: &a) else { return 0.32 }
        func lum(_ k: Double) -> Double {
            func f(_ c: CGFloat) -> Double {
                let v = Double(c) * (1 - k)
                return v <= 0.04045 ? v / 12.92 : pow((v + 0.055) / 1.055, 2.4)
            }
            return 0.2126 * f(r) + 0.7152 * f(g) + 0.0722 * f(b)
        }
        var k = 0.32
        while k < 0.65, 1.05 / (lum(k) + 0.05) < 4.6 { k += 0.01 }
        return k
    }
    var body: some View {
        Image(systemName: symbol)
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: SettingsMetrics.iconSize, height: SettingsMetrics.iconSize)
            .background { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(color).overlay { RoundedRectangle(cornerRadius: 8, style: .continuous).fill(Color.black.opacity(darken818)) } }   // 818 自适应压黑，白图标对比≥4.6
    }
}

struct SettingsSection<Content: View>: View {
    var title: String? = nil
    var footer: String? = nil
    var dividerInset: CGFloat = 58
    @ViewBuilder var content: Content

    var body: some View {
        VStack(alignment: .leading, spacing: 0) {
            if let title {
                Text(title)
                    .font(.system(size: SettingsMetrics.headerSize, weight: .semibold))
                    .lineLimit(1).minimumScaleFactor(0.8)   // 842 长标题不撑宽整页
                    .foregroundStyle(.secondary)
                    .padding(.horizontal, SettingsMetrics.hPadding + 16)
                    .padding(.bottom, 8)
            }
            Group(subviews: content) { rows in
                VStack(spacing: 0) {
                    ForEach(rows) { row in
                        row
                        if row.id != rows.last?.id {
                            Divider().padding(.leading, dividerInset)
                        }
                    }
                }
            }
            .background(SettingsMetrics.cardFill,
                        in: RoundedRectangle(cornerRadius: SettingsMetrics.cardRadius, style: .continuous))
            .padding(.horizontal, SettingsMetrics.hPadding)
            if let footer {
                Text(footer)
                    .font(.system(size: SettingsMetrics.footerSize))
                    .foregroundStyle(.secondary)
                    .lineSpacing(2)
                    .padding(.horizontal, SettingsMetrics.hPadding + 16)
                    .padding(.top, 8)
            }
        }
    }
}

struct SettingsRowLayout<Trailing: View>: View {
    var icon: (String, Color)? = nil
    let title: String
    var subtitle: String? = nil
    var titleColor: Color = .primary
    @ViewBuilder var trailing: Trailing

    var body: some View {
        HStack(spacing: 12) {
            if let icon { SettingsIcon(symbol: icon.0, color: icon.1) }
            VStack(alignment: .leading, spacing: 1) {
                Text(title)
                    .font(.system(size: SettingsMetrics.titleSize))
                    .foregroundStyle(titleColor)
                    .lineLimit(1)
                    .minimumScaleFactor(0.85)
                if let subtitle {
                    Text(subtitle)
                        .font(.system(size: SettingsMetrics.subtitleSize))
                        .foregroundStyle(.secondary)
                        .lineLimit(1)
                        .minimumScaleFactor(0.8)
                }
            }
            Spacer(minLength: 8)
            trailing
        }
        .padding(.horizontal, SettingsMetrics.hPadding)
        .frame(minHeight: subtitle == nil ? SettingsMetrics.rowHeight : SettingsMetrics.rowHeightWithSubtitle)
        .contentShape(Rectangle())
    }
}

struct SettingsChevron: View {
    var body: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 13, weight: .semibold))
            .foregroundStyle(.tertiary)
    }
}

struct SettingsNavRow: View {
    var icon: (String, Color)? = nil
    let title: String
    var subtitle: String? = nil
    var value: String? = nil
    let action: () -> Void

    var body: some View {
        Button(action: action) {
            SettingsRowLayout(icon: icon, title: title, subtitle: subtitle) {
                HStack(spacing: 6) {
                    if let value {
                        Text(value)
                            .font(.system(size: SettingsMetrics.valueSize))
                            .foregroundStyle(.secondary)
                            .monospacedDigit()
                    }
                    SettingsChevron()
                }
            }
        }
        .buttonStyle(.plain)
    }
}

struct SettingsToggleRow: View {
    var icon: (String, Color)? = nil
    let title: String
    var subtitle: String? = nil
    @Binding var isOn: Bool

    var body: some View {
        SettingsRowLayout(icon: icon, title: title, subtitle: subtitle) {
            Toggle("", isOn: $isOn)
                .labelsHidden()
                .tint(.green)
        }
    }
}

struct SettingsPickerRow<T: Hashable>: View {
    var icon: (String, Color)? = nil
    let title: String
    var subtitle: String? = nil
    @Binding var selection: T
    let options: [(T, String)]

    private var currentLabel: String {
        options.first { $0.0 == selection }?.1 ?? ""
    }

    var body: some View {
        SettingsRowLayout(icon: icon, title: title, subtitle: subtitle) {
            Menu {
                Picker(title, selection: $selection) {
                    ForEach(options, id: \.0) { Text($0.1).tag($0.0) }
                }
            } label: {
                HStack(spacing: 4) {
                    Text(currentLabel)
                        .font(.system(size: SettingsMetrics.valueSize))
                    Image(systemName: "chevron.up.chevron.down")
                        .font(.system(size: 11, weight: .semibold))
                }
                .foregroundStyle(.secondary)
            }
        }
    }
}

struct SettingsValueRow: View {
    var icon: (String, Color)? = nil
    let title: String
    let value: String
    var body: some View {
        SettingsRowLayout(icon: icon, title: title) {
            Text(value)
                .font(.system(size: SettingsMetrics.valueSize))
                .foregroundStyle(.secondary)
                .monospacedDigit()
        }
    }
}

struct SettingsDestructiveRow: View {
    let title: String
    var subtitle: String? = nil      // 933 禁用/忙时写明原因
    var disabled = false
    let confirmTitle: String
    let confirmMessage: String
    let action: () -> Void
    @State private var asking = false

    var body: some View {
        Button { asking = true } label: {
            SettingsRowLayout(title: title, subtitle: subtitle, titleColor: disabled ? .secondary : .red) { EmptyView() }
        }
        .buttonStyle(.plain)
        .disabled(disabled)
        .confirmationDialog(confirmTitle, isPresented: $asking, titleVisibility: .visible) {
            Button(title, role: .destructive, action: action)
            Button("取消", role: .cancel) {}
        } message: {
            Text(confirmMessage)
        }
    }
}

struct SettingsPage<Content: View>: View {
    let title: String
    var spacing: CGFloat = 24
    @ViewBuilder var content: Content
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        ScrollView {
            VStack(spacing: spacing) {
                content
            }
            .padding(.top, 8)
            .padding(.bottom, SettingsMetrics.bottomInset)
            .frame(maxWidth: Device.isPad ? 800 : .infinity)   // 978 iPad 设置子页内容封顶800居中，手机不变
            .frame(maxWidth: .infinity)
        }
        .safeAreaInset(edge: .top, spacing: 0) {
            ZStack {
                Text(title)
                    .font(.system(size: SettingsMetrics.pageTitleSize, weight: .semibold))
                HStack {
                    Button { dismiss() } label: {
                        Image(systemName: "chevron.left")
                            .font(.system(size: 17, weight: .semibold))
                            .foregroundStyle(.primary)
                            .frame(width: 44, height: 44)
                            .glass(in: Circle(), interactive: true)
                            .contentShape(Circle())
                    }
                    .buttonStyle(.plain)
                    Spacer()
                }
            }
            .padding(.horizontal, SettingsMetrics.hPadding)
            .padding(.vertical, 4)
            .frame(maxWidth: Device.isPad ? 800 : .infinity)   // 978 顶栏与内容同宽800居中
            .frame(maxWidth: .infinity)
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .whitePage758()
        .dynamicTypeSize(.large)
    }
}
