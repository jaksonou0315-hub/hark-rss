import SwiftUI

// 789 电子书所有页面顶部按钮按用户 ReaderTopButtons 代码：圆形透明玻璃钮 44、
// 墨色 #2A1F17、图标 17 semibold、白影 0.6/2、titleInset 64（8+44+12）。
// 适配：部署目标 iOS 18，用户代码 glassEffect/GlassEffectContainer 为 iOS 26 API，
// 改走全应用 glass(in:interactive:)（iOS 26 真 Glass.clear interactive，旧系统回退），
// 数值不变。字号锁定 dynamicTypeSize(.large) 由各页已有口径承担，图标固定 17 不跟系统变。

enum ReaderTop {
    static let ink = Color(red: 0.165, green: 0.122, blue: 0.09) // #2A1F17
    /// 标题顶部要让出的距离：8 上边距 + 44 按钮 + 12 空隙
    static let titleInset: CGFloat = 64
    /// 791 电子书顶行统一落点：忽略安全区的页面（书架/搜索/详情/首页三点）原各写
    /// S750(64)/S750(60)/offset 70，顶钮上下错位、左右边距 18/10 不一；统一为
    /// 安全区顶 + 6（626 全应用口径）、左右 16，与首页/继续阅读固定层同行对齐。
    @MainActor static var top791: CGFloat {
        let safe = (UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
            .first?.keyWindow?.safeAreaInsets.top) ?? 0
        return safe + 6
    }
    static let side791: CGFloat = 16
}

struct GlassCircleLabel: View {
    let systemName: String
    var body: some View {
        Image(systemName: systemName)
            .font(.system(size: 17, weight: .semibold))
            .foregroundStyle(ReaderTop.ink)
            .shadow(color: .white.opacity(0.6), radius: 2)
            .frame(width: 44, height: 44)
            .contentShape(.circle)
            .glass(in: Circle(), interactive: true)
    }
}

struct GlassCircleButton: View {
    let systemName: String
    var action: () -> Void = {}
    var body: some View {
        Button(action: action) { GlassCircleLabel(systemName: systemName) }
            .buttonStyle(.plain)
    }
}

struct ReaderTopButtons<MenuContent: View>: View {
    var onBack: () -> Void
    var showsMenu: Bool = true
    @ViewBuilder var menu: () -> MenuContent
    var body: some View {
        HStack {
            GlassCircleButton(systemName: "chevron.left", action: onBack)
                .accessibilityLabel("返回")
            Spacer()
            if showsMenu {
                Menu { menu() } label: { GlassCircleLabel(systemName: "ellipsis") }
                    .accessibilityLabel("更多")
            }
        }
        .padding(.horizontal, 16)
        .padding(.top, 8)
    }
}

extension View {
    func readerTopButtons<M: View>(onBack: @escaping () -> Void,
                                   @ViewBuilder menu: @escaping () -> M) -> some View {
        self.overlay(alignment: .top) { ReaderTopButtons(onBack: onBack, menu: menu) }
            .toolbar(.hidden, for: .navigationBar)
    }
    func readerBackButton(onBack: @escaping () -> Void) -> some View {
        self.overlay(alignment: .top) {
            ReaderTopButtons(onBack: onBack, showsMenu: false) { EmptyView() }
        }
        .toolbar(.hidden, for: .navigationBar)
    }
}
