import SwiftUI

// MARK: - 长按菜单锁（1.23.38，用户要求「所有长按菜单都锁定不乱跳」）
// 长按菜单打开期间，后台的片库刷新（元数据补拉、豆瓣、厂牌补拉、边扫边显示、分类变更通知）先压住，
// 菜单关掉后再一次性生效；这样菜单背后的列表不会重排，菜单本身也不会被重建而跳动。
// 用法：把 .lockedContextMenu { … } 换成 .lockedContextMenu { … }。

@MainActor
enum MenuGate {
    private(set) static var openCount = 0
    static var isOpen: Bool { openCount > 0 }
    private static var queued: [String: () -> Void] = [:]
    private static var order: [String] = []
    private static var watchdog: Task<Void, Never>?

    // 首页书架原来的接口（1.22.x）：busy = 菜单开着或刚关 0.5 秒内；pending = 有一次重建被压住
    static var pending = false
    private static var closedAt = Date.distantPast
    static var busy: Bool { isOpen || Date().timeIntervalSince(closedAt) < 0.5 }
    static func open() { opened() }
    static func close() { closed() }
    static func flushSoon() {
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.55) { NotificationCenter.default.post(name: .menuGateFlush, object: nil) }
    }

    /// 给 MenuFreeze 的 ==（非主线程隔离）读：菜单开着时菜单内容不重算
    nonisolated(unsafe) static var frozen = false

    static func opened() {
        openCount += 1
        frozen = true
        // 保险：万一系统没回调关闭，40 秒后自动解锁，不让片库一直不更新
        watchdog?.cancel()
        watchdog = Task { @MainActor in
            try? await Task.sleep(nanoseconds: 40_000_000_000)
            guard !Task.isCancelled, openCount > 0 else { return }
            openCount = 0
            frozen = false
            closedAt = Date()
            drain(); flushSoon()
        }
    }

    /// 1.23.179：长按菜单点了「移到分类」后菜单已收起，但系统有时不回调关闭 → 一直 busy，首页 40 秒内不刷新（移动完还在原地）。
    /// 弹出分类面板时强制解锁。
    static func reset() {
        guard openCount > 0 else { return }
        openCount = 0; frozen = false; closedAt = .distantPast
        watchdog?.cancel(); watchdog = nil
        drain(); flushSoon()
    }

    static func closed() {
        openCount = max(0, openCount - 1)
        if openCount == 0 { frozen = false; closedAt = Date(); watchdog?.cancel(); watchdog = nil; drain(); flushSoon() }
    }

    /// 菜单开着就排队（同一个 key 只留最后一次），关了马上执行
    static func after(_ key: String, _ f: @escaping () -> Void) {
        guard isOpen else { f(); return }
        if queued[key] == nil { order.append(key) }
        queued[key] = f
    }

    static func post(_ name: Notification.Name) {
        after("post." + name.rawValue) { NotificationCenter.default.post(name: name, object: nil) }
    }

    /// 后台任务在改片库前等菜单关掉
    static func waitClosed() async {
        while isOpen { try? await Task.sleep(nanoseconds: 250_000_000) }
    }

    private static func drain() {
        let fs = order.compactMap { queued[$0] }
        queued = [:]; order = []
        // 稍等菜单收起动画结束再刷新
        guard !fs.isEmpty else { return }
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { fs.forEach { $0() } }
    }
}

extension View {
    /// 和 .contextMenu 一样，只是菜单打开期间锁住后台刷新
    func lockedContextMenu<M: View>(@ViewBuilder menuItems: () -> M) -> some View {
        // 1.23.47：连「挂菜单的格子」一起冻住。以前只冻菜单内容，格子本身被重绘（音乐进度、片库刷新）时
        // SwiftUI 仍会把菜单整个交给 UIKit 更新一次，菜单就滚回顶部（用户录屏 2026-12-07）。
        MenuFreeze(content: contextMenu {
            // 1.23.40：菜单开着时，海报格子因为片库更新被重绘，也不重建菜单内容（否则菜单会滚回顶部、闪一下）
            MenuFreeze(content: Group { menuItems() }
                .onAppear { MenuGate.opened() }
                .onDisappear { MenuGate.closed() })
                .equatable()
        })
        .equatable()
    }
}

/// 菜单打开期间 == 永远为真，SwiftUI 就不会重算菜单内容
struct MenuFreeze<C: View>: View, Equatable {
    let content: C
    nonisolated static func == (a: Self, b: Self) -> Bool { MenuGate.frozen }
    var body: some View { content }
}
