import Foundation
import Combine

// 836 IPTVStore 数据层桥接现有直播：只是 LiveTVStore816 的门面别名层，
// 不建第二份数据——订阅/频道/收藏/最近/EPG 全走现有 live816.* 存档与
// 830 启用开关口径，任何页面用 IPTVStore.shared 与用 LiveTVStore816.shared
// 看到的是同一份数据、同一套刷新/解析/落盘。

/// IPTV 模型即现有直播模型（类型别名，不复制结构、不另存一份）
typealias IPTVSubscription = LiveSubscription816
typealias IPTVChannel = LiveChannel816
typealias IPTVProgram = LiveProgram816

@MainActor
final class IPTVStore: ObservableObject {
    static let shared = IPTVStore()

    /// 唯一数据源：现有直播 store
    let live = LiveTVStore816.shared
    private var cancellable836: AnyCancellable?

    private init() {
        // 现有 store 任何 @Published 变化都转发，SwiftUI 用 IPTVStore 也能刷新
        cancellable836 = live.objectWillChange.sink { [weak self] _ in
            self?.objectWillChange.send()
        }
    }

    // MARK: 读（全部转发，显示面走 830 启用过滤）
    var subscriptions: [IPTVSubscription] { live.subscriptions }
    var channels: [IPTVChannel] { live.visibleChannels830 }
    var allChannels: [IPTVChannel] { live.channels }
    var groups: [String] { live.groups }
    var favorites: Set<String> { live.favorites }
    var favoriteChannels: [IPTVChannel] { live.favoriteChannels }
    var recentChannels: [IPTVChannel] { live.recentChannels }
    var programs: [IPTVProgram] { live.programs }
    var hasEPG: Bool { live.hasEPG }
    var refreshing: Set<UUID> { live.refreshing }
    var refreshingEPG: Bool { live.refreshingEPG }
    var epgLastError: String? { live.epgLastError818 }
    var loaded: Bool { live.loaded820 }
    // 837 首页/指南原口径别名（同转发，不另算）
    var visibleChannels830: [IPTVChannel] { live.visibleChannels830 }
    var hasEnabledSub830: Bool { live.hasEnabledSub830 }
    var loaded820: Bool { live.loaded820 }
    var epgLastError818: String? { live.epgLastError818 }

    func channels(in group: String?) -> [IPTVChannel] { live.channels(in: group) }
    func channel(_ id: String) -> IPTVChannel? { live.channel(id) }
    func nowNext(for c: IPTVChannel, at date: Date = Date())
        -> (now: IPTVProgram?, next: IPTVProgram?) { live.nowNext(for: c, at: date) }
    func programs(for c: IPTVChannel, day: Date) -> [IPTVProgram] { live.programs(for: c, day: day) }
    func programs867(for c: IPTVChannel, from: Date, to: Date) -> [IPTVProgram] {
        live.programs867(for: c, from: from, to: to)
    }

    // MARK: 写（全部转发现有实现：去重/后台刷新/EPG/落盘口径不变）
    @discardableResult
    func addSubscription(name: String, url: String, epgURL: String = "") async -> String? {
        await live.addSubscription(name: name, url: url, epgURL: epgURL)
    }
    func updateSubscription(_ s: IPTVSubscription) async { await live.updateSubscription(s) }
    func removeSubscription(_ s: IPTVSubscription) { live.removeSubscription(s) }
    func setEnabled(_ on: Bool, for id: UUID) { live.setEnabled830(on, for: id) }
    func refresh(_ id: UUID) async { await live.refresh(id) }
    func refreshAll() async { await live.refreshAll() }
    @discardableResult
    func refreshEPG() async -> String { await live.refreshEPG() }
    func toggleFavorite(_ c: IPTVChannel) { live.toggleFavorite(c) }
    func markRecent(_ c: IPTVChannel) { live.markRecent(c) }
}
