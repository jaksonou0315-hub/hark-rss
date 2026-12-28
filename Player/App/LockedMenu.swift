import SwiftUI

// MARK: - 点按菜单锁（1.23.58，用户要求「所有点击打开的框都锁定」）
// 以前只有长按菜单（.lockedContextMenu）锁住了；页面上 ⋯ 之类点一下打开的 Menu 没锁，
// 打开期间音乐进度、片库刷新让页面重绘，菜单就滚回顶部、闪、甚至叠成两份（用户录屏 2026-12-07 09:52 专辑页）。
// 这里照搬 lockedContextMenu 的做法，不改 MenuGate 本身：打开时 MenuGate.opened()，关掉时 closed()，
// 菜单按钮和菜单内容都包 MenuFreeze，打开期间不重算。所有 Menu 一律写成 LockedMenu。
struct LockedMenu<Content: View, L: View>: View {
    // 和系统 Menu 一样当场生成（不用逃逸闭包，调用处可以照常捕获非逃逸参数）
    private let content: Content
    private let label: L

    init(@ViewBuilder content: () -> Content, @ViewBuilder label: () -> L) {
        self.content = content()
        self.label = label()
    }

    // 1.23.100：菜单里点选项时还处于冻结中，改动（第几季 / 电影·电视剧）被跳过；关掉后再刷新一次标签
    @State private var gen = 0
    @State private var gateToken941: UUID?   // 941 持有者 token 精确配对，过期迟到关闭不误减别人

    var body: some View {
        MenuFreeze(content: Menu {
            MenuFreeze(content: Group { content }
                .onAppear { if gateToken941 == nil { gateToken941 = MenuGate.opened() } }
                .onDisappear {
                    if let t = gateToken941 { MenuGate.closed(t); gateToken941 = nil }
                    else { MenuGate.closed() }
                })
                .equatable()
        } label: { label })
        .equatable()
        .onReceive(NotificationCenter.default.publisher(for: .menuGateFlush)) { _ in gen &+= 1 }
        .background(Color.clear.opacity(gen == -1 ? 1 : 0))
    }
}

extension LockedMenu where L == Text {
    init(_ title: String, @ViewBuilder content: () -> Content) {
        self.init(content: content) { Text(title) }
    }
}

extension LockedMenu where L == Label<Text, Image> {
    init(_ title: String, systemImage: String, @ViewBuilder content: () -> Content) {
        self.init(content: content) { Label(title, systemImage: systemImage) }
    }
}
