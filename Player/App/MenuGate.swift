import SwiftUI

// MARK: - 长按菜单锁（1.23.38，用户要求「所有长按菜单都锁定不乱跳」）
// 长按菜单打开期间，后台的片库刷新（元数据补拉、豆瓣、厂牌补拉、边扫边显示、分类变更通知）先压住，
// 菜单关掉后再一次性生效；这样菜单背后的列表不会重排，菜单本身也不会被重建而跳动。
// 用法：把 .lockedContextMenu { … } 换成 .lockedContextMenu { … }。

@MainActor
enum MenuGate {
    // 941 持有者 token + 各自过期时刻：原匿名计数 + 单 watchdog 每次
    // opened() 重置 40 秒、到时清零全部——后开的菜单会被先开菜单的
    // watchdog 提前解锁，或反过来把锁拖长；过期持有者迟到的 closed()
    // 还会误减别人的计数。现在 watchdog 只清已过期的持有者，
    // closed(token) 只减自己、已过期被清的迟到关闭是空操作。
    private static var holders941: [UUID: Date] = [:]   // token → 过期时刻（打开 +40 秒保险）
    private static var anonOrder941: [UUID] = []        // 匿名持有者（菜单内容无可靠状态存储）按打开顺序
    static var openCount: Int { holders941.count }
    static var isOpen: Bool { !holders941.isEmpty }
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

    /// 打开登记一个持有者并返回 token。tracked=true 的调用方（弹窗中心/
    /// @State 能存 token 的）关闭时 closed(token) 精确配对；菜单内容
    /// 这类存不住 token 的走匿名队列，closed() 减最老的匿名持有者，
    /// 不碰 tracked 持有者。
    @discardableResult
    static func opened(tracked: Bool = false) -> UUID {
        let token = UUID()
        holders941[token] = Date().addingTimeInterval(40)   // 保险：系统没回调关闭，40 秒后只清这个持有者
        if !tracked { anonOrder941.append(token) }
        frozen = true
        armWatchdog941()
        return token
    }

    /// 1.23.179：长按菜单点了「移到分类」后菜单已收起，但系统有时不回调关闭 → 一直 busy，首页 40 秒内不刷新（移动完还在原地）。
    /// 弹出分类面板时强制解锁（清全部持有者，含 tracked——面板盖住一切菜单）。
    static func reset() {
        guard !holders941.isEmpty else { return }
        holders941 = [:]; anonOrder941 = []
        frozen = false; closedAt = .distantPast
        watchdog?.cancel(); watchdog = nil
        drain(); flushSoon()
    }

    static func closed(_ token: UUID? = nil) {
        if let token {
            guard holders941.removeValue(forKey: token) != nil else { return }   // 已过期被 watchdog 清掉：迟到关闭不误减别人
            anonOrder941.removeAll { $0 == token }
        } else {
            // 匿名关闭：减最老的匿名持有者；没有匿名持有者就空操作，
            // 绝不拿 tracked 持有者抵数
            guard let oldest = anonOrder941.first(where: { holders941[$0] != nil }) else { return }
            holders941[oldest] = nil
            anonOrder941.removeAll { $0 == oldest }
        }
        afterRemoval941()
    }

    private static func afterRemoval941() {
        if holders941.isEmpty {
            frozen = false; closedAt = Date()
            watchdog?.cancel(); watchdog = nil
            drain(); flushSoon()
        } else {
            armWatchdog941()   // 最早过期者可能已变，重新对表
        }
    }

    /// watchdog 只对最早过期时刻计时，到时只清已过期的持有者；
    /// 还有未过期持有者就继续锁、重新对表，不清零全部。
    private static func armWatchdog941() {
        watchdog?.cancel(); watchdog = nil
        guard let earliest = holders941.values.min() else { return }
        let delay = max(0, earliest.timeIntervalSinceNow)
        watchdog = Task { @MainActor in
            try? await Task.sleep(nanoseconds: UInt64(delay * 1_000_000_000))
            guard !Task.isCancelled else { return }
            let now = Date()
            let expired = holders941.filter { $0.value <= now }.map(\.key)
            guard !expired.isEmpty else { armWatchdog941(); return }
            for t in expired { holders941[t] = nil }
            anonOrder941.removeAll { holders941[$0] == nil }
            afterRemoval941()
        }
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
        // 935 上限 12 秒：关闭回调丢失时不冻结到 40 秒 watchdog，超时先放行（列表可能轻微重排）
        var waited = 0
        while isOpen && waited < 48 { try? await Task.sleep(nanoseconds: 250_000_000); waited += 1 }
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
    func lockedContextMenu<M: View>(@ViewBuilder menuItems: @escaping () -> M) -> some View {
        // 1.23.47：连「挂菜单的格子」一起冻住。以前只冻菜单内容，格子本身被重绘（音乐进度、片库刷新）时
        // SwiftUI 仍会把菜单整个交给 UIKit 更新一次，菜单就滚回顶部（用户录屏 2026-12-07）。
        MenuFreeze(content: LockedContextMenu941(content: self, menuItems: menuItems))
            .equatable()
    }
}

/// 菜单打开期间 == 永远为真，SwiftUI 就不会重算菜单内容
struct MenuFreeze<C: View>: View, Equatable {
    let content: C
    nonisolated static func == (a: Self, b: Self) -> Bool { MenuGate.frozen }
    var body: some View { content }
}

/// 941 长按菜单持有者 token 存 @State 精确配对关闭；状态若被系统菜单
/// 宿主丢弃，onDisappear 退回匿名关闭（减最老匿名持有者），不误减
/// tracked 弹窗持有者。
private struct LockedContextMenu941<C: View, M: View>: View {
    let content: C
    @ViewBuilder var menuItems: () -> M
    @State private var gateToken941: UUID?

    var body: some View {
        content.contextMenu {
            // 1.23.40：菜单开着时，海报格子因为片库更新被重绘，也不重建菜单内容（否则菜单会滚回顶部、闪一下）
            MenuFreeze(content: Group { menuItems() }
                .onAppear { if gateToken941 == nil { gateToken941 = MenuGate.opened() } }
                .onDisappear {
                    if let t = gateToken941 { MenuGate.closed(t); gateToken941 = nil }
                    else { MenuGate.closed() }
                })
                .equatable()
        }
    }
}
