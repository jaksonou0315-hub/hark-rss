import SwiftUI
import Combine
import UIKit

// MARK: - Palette

enum HomeStyle {
    static let bg = NeutralGray1001.top // 1001 中性深灰（原 #171939 海军蓝），同 VideoBackdrop 兜底顶色
    static let card = Color.white.opacity(0.10)
}


// MARK: - 1023 海报兜底链（影视海报审计 H3/H4/M10/M11/M13）

/// 1023 同图判定：TMDB poster w500 与 posterHi w780 路径尾名相同才是同一张图；
/// 本地 NFO poster（local.hark …-p.jpg）与 TMDB posterHi 尾名不同 = 不同图，
/// hero 不再拿 TMDB 图顶掉本地图（原卡 poster / hero posterHi 两张脸）。
func sameArt1023(_ a: URL?, _ b: URL?) -> Bool {
    guard let a, let b, !a.lastPathComponent.isEmpty else { return false }
    return a.lastPathComponent == b.lastPathComponent
}

/// 1023 M9 尺寸档位：TMDB 图按显示尺寸换档（只换 /t/p/<档>/ 段，非 TMDB 原样）。
/// 换档图 404 时由 PosterChain1023 回退原档，不会变占位。
func tmdbSize1023(_ u: URL?, _ size: String) -> URL? {
    guard let u, (u.host ?? "").hasSuffix("tmdb.org") else { return u }
    let parts = u.absoluteString.components(separatedBy: "/t/p/")
    guard parts.count == 2, let slash = parts[1].firstIndex(of: "/") else { return u }
    return URL(string: parts[0] + "/t/p/" + size + String(parts[1][slash...]))
}

/// 1031 手机/iPad 海报分通道（用户定）：手机只取竖 poster/posterHi，
/// 绝不取 backdrop；iPad 只取横 backdrop/detailsBackdrop，绝不取 poster。
/// 卡片/hero/轮播/详情/背景/预取共用此入口，无跨通道兜底；
/// 本通道无图或加载失败就占位，不拿另一通道的图顶替。
/// 1032 R5 链出口去重：去 nil 与重复地址保序（posterHi==poster、still 已 w780）。
func dedup1031(_ xs: [URL?]) -> [URL?] {
    var seen = Set<URL>()
    return xs.filter { u in guard let u else { return false }; return seen.insert(u).inserted }
}
/// 1036 竖海报链：同图多尺寸兜底（w780/w342），绝不拿横图放大裁顶替。
func posterChain1036(poster: URL?, posterHi: URL? = nil) -> [URL?] {
    let hiFirst = posterHi != nil && (poster == nil || sameArt1023(posterHi, poster))
    return dedup1031([hiFirst ? posterHi : nil, poster, hiFirst ? nil : posterHi,
                      tmdbSize1023(poster, "w780"), tmdbSize1023(poster, "w342")])
}
func artChain1031(poster: URL?, backdrop: URL?, posterHi: URL? = nil, detailsBackdrop: URL? = nil) -> [URL?] {
    // 1034 同通道多尺寸兜底：分通道后手机链只剩 poster 一张、iPad 只剩 backdrop，
    // 单张一次下载失败/被失败账封禁就整卡占位（1033 全屏图片加载失败，
    // 以前跨通道兜底把 poster 的失败盖住了）。同一张图的其它尺寸档仍是本通道：
    // 手机竖图 w780/w342、iPad 横图 w780，链首失败落下一档，不跨通道。
    if Device.isPad { return dedup1031([backdrop, detailsBackdrop, tmdbSize1023(backdrop, "w780")]) }
    return posterChain1036(poster: poster, posterHi: posterHi)
}
/// 1036 iPad 首页卡片竖海报（用户定：首页电影竖海报，只有顶部大图 hero 用横图）：
/// 首页卡片两端都走竖海报链；hero/详情 iPad 横图口径不变，手机原本就是竖图不变。
func homeCardChain1036(_ it: LibraryItem) -> [URL?] { posterChain1036(poster: it.poster) }
func homeCardURL1036(_ it: LibraryItem) -> URL? { firstArt1031(homeCardChain1036(it)) }
/// 1040 横图链（同图多尺寸）：手机最近更新横框主链 / 竖图全链失败后的最后兜底。
func backdropChain1040(_ it: LibraryItem) -> [URL?] {
    dedup1031([it.backdrop, tmdbSize1023(it.backdrop, "w780")])
}
/// 1044 最近更新取图：手机/iPad 都横图 backdrop 优先填满横框、竖海报失败兜底
/// （用户定 iPad 最近更新用横图，推翻 1036 iPad 卡全竖中这一条；书架/类型卡仍竖海报）。
func wideChain1040(_ it: LibraryItem) -> [URL?] { backdropChain1040(it) }
func wideFallback1040(_ it: LibraryItem) -> [URL?] { homeCardChain1036(it) }
func wideURL1040(_ it: LibraryItem) -> URL? { firstArt1031(wideChain1040(it)) }
/// 1032 R2 链首图：预取/取色/背景与显示同一张。
func firstArt1031(_ chain: [URL?]) -> URL? { chain.lazy.compactMap { $0 }.first }
func itemArtChain1031(_ it: LibraryItem) -> [URL?] { artChain1031(poster: it.poster, backdrop: it.backdrop) }
func itemArtURL1031(_ it: LibraryItem) -> URL? { firstArt1031(itemArtChain1031(it)) }
func hasArt1031(_ it: LibraryItem) -> Bool { itemArtURL1031(it) != nil }
/// 1032 R1 合集图统一入口：手机合集竖海报、iPad 合集横图（模型暂无横图传 [] 靠成员兜）。
func collectionArtURL1031(posters: [URL], backdrops: [URL] = []) -> URL? {
    Device.isPad ? backdrops.first : posters.first
}
/// 选集/继续观看：still 是单集图（两端共用），兜底只走本机通道海报。
func episodeArtChain1031(still: URL?, poster: URL?, backdrop: URL?) -> [URL?] {
    dedup1031([tmdbSize1023(still, "w780"), still] + artChain1031(poster: poster, backdrop: backdrop))
}
/// 1032 R6 删死参数 padWide（按设备分通道，分屏/横屏不换通道）。
func heroChain1023(poster: URL?, backdrop: URL?, posterHi: URL?, detailsBackdrop: URL?) -> [URL?] {
    artChain1031(poster: poster, backdrop: backdrop, posterHi: posterHi, detailsBackdrop: detailsBackdrop)
}
/// 1032 R2 hero 链首（posterHi/detailsBackdrop 取 TMDB 缓存，与 hero 显示同源）。
func heroFirstArt1032(_ it: LibraryItem) -> URL? {
    let d = TMDB.detailsId(it).flatMap { TMDB.cachedDetails(id: $0, tv: it.isTV) }
    return firstArt1031(heroChain1023(poster: it.poster, backdrop: it.backdrop, posterHi: d?.posterHi, detailsBackdrop: d?.backdrop))
}

/// 1023 链式海报：按序兜底（poster→backdrop、still→backdrop→poster、
/// posterHi→w500→backdrop…），走 PosterCache（内存→磁盘→网络/代理/失败账本），
/// 本地假 URL（local.hark）只读盘不发必失败的网络请求、不记失败账。
/// 两遍加载：先本地/缓存（低优先图先上屏当 interim），再网络补高优先图，
/// 高清到位交叉淡入（详情/hero 不闪换、不先灰后图）。
/// 宽高比失配（backdrop 进 2:3、竖版 poster 进 16:9、小屏 hero 会裁标题时）
/// 同图模糊铺底 + 完整显示，不裁成竖条/横带、不裁头；接近同比例才 fill。
/// 占位分状态（M13）：加载中转圈 / 加载失败图标+字 / 无图 film+片名。
struct PosterChain1023: View {
    var urls: [URL?]
    var title: String = ""
    /// hero/背景类大图占位：只留渐变+小状态图标，不压片名
    var bare1023 = false
    /// 演职头像：方框 fill 但顶对齐，裁下巴不裁头（M11）
    var fillTop1023 = false
    /// 1027 手机海报卡：恒 fill 裁切，不留上下色带（backdrop 进 2:3 卡也填满）
    var fillOnly1027 = false
    /// 1028 手机原海报口径：严格按序加载，poster 没失败前不拿 backdrop interim 顶替
    var strict1028 = false
    /// 1030 hero 原版口径：完整显示优先（比例失配 fit+模糊铺底，绝不 fill 裁人），
    /// 兜底图先上屏后仍按原 PosterImage 节奏重试高优先竖海报、成功即换回，
    /// 不让一次失败把 backdrop 永久顶替原海报。
    var hero1030 = false
    /// 1040 最后兜底链：主链全档真失败后才试，绝不 interim 顶替；
    /// 兜底图上屏后仍按 3/8/20 秒重试主链，成功换回。兜底图恒 fit 完整显示不放大裁。
    var fallback1040: [URL?] = []
    /// 1040 类型卡快速定案：先查任意档缓存，再并行竞速、在屏 attempts=2
    /// （1050：原 attempts=1 只试记忆中的一条代理路，试错路就定案失败；
    /// 2 次直连/代理两路各试一次），不再串行三档×三次重试转圈。
    var fast1040 = false
    /// 1050 竖海报全链失败时触发条目海报自愈（重列目录拿新地址/重读 NFO），
    /// LibraryStore 侧去重+12 小时冷却+串行批量，视图层只报 item id。
    var healItemID1050: String? = nil
    /// 1053 M2 合集卡报自愈：合集图/成员图全链失败时逐个成员报（Library
    /// 侧按各自图状态去重/冷却，TMDB 成员自动跳过）。
    var healItemIDs1053: [String] = []
    /// 1040 图上屏回调（类型卡卡底复用首图，不再第二份 PosterChain 重复加载同图）
    var onImage1040: ((UIImage) -> Void)? = nil
    @State private var image: UIImage?
    @State private var loadedURL: URL?
    @State private var phase1023 = 0   // 0 加载中 1 失败 2 无图
    @State private var healSent1050: String? = nil   // 1050 同一链只触发一次自愈
    @State private var healSentAt1053: Date? = nil   // 1053 M3 冷却过期后同链可重报
    @ObservedObject private var healState1055 = PosterHealState1055.shared   // 1055 自愈中/失败冷却可见

    private var chain: [URL] {
        var seen = Set<URL>(); var out: [URL] = []
        for u in urls { if let u, seen.insert(u).inserted { out.append(u) } }
        return out
    }

    // 1026 编译修复：链 id 拆显式类型，body 不再内联集合表达式
    private var fallbackChain1040: [URL] {
        var seen = Set<URL>(chain); var out: [URL] = []
        for u in fallback1040 { if let u, seen.insert(u).inserted { out.append(u) } }
        return out
    }
    private var chainID1026: String {
        let parts: [String] = chain.map(\.absoluteString) + ["#"] + fallbackChain1040.map(\.absoluteString)
        return parts.joined(separator: "|")
    }

    var body: some View {
        GeometryReader { geo in
            ZStack {
                LinearGradient(colors: [NeutralGray1001.top, NeutralGray1001.bottom],
                               startPoint: .top, endPoint: .bottom)
                if let image {
                    art1023(image, geo.size)
                        .id(loadedURL)
                        .transition(.opacity)
                } else {
                    placeholder1023
                }
            }
            .frame(width: geo.size.width, height: geo.size.height)
            .clipped()
        }
        .task(id: chainID1026) { await load1023() }
        .task(id: "heal1053|" + chainID1026) { await healCooldownRetry1053() }   // 1053 M3
        // 后台预缓存/重刮把链首图落盘了：当前显示的是兜底图或占位时换回链首
        .onReceive(PosterBus.channel(chain.first)) { u in
            guard loadedURL != u else { return }
            Task { await load1023() }
        }
        .accessibilityLabel(title.isEmpty ? "海报" : title)
    }

    @ViewBuilder private func art1023(_ img: UIImage, _ size: CGSize) -> some View {
        let imgA = img.size.width / max(img.size.height, 1)
        let frameA = size.width / max(size.height, 1)
        // 横图进竖框（比值>1.35 会裁成竖条）或竖图进横/方框（frameA/imgA>1.02
        // 会上下裁标题/头）→ 完整显示；其余接近同比例 fill 只裁一点边。
        let isFallback1040 = loadedURL.map { fallbackChain1040.contains($0) } ?? false
        let fit = !fillTop1023 && (isFallback1040 || ((!fillOnly1027 || hero1030) && (imgA / frameA > 1.35 || frameA / imgA > 1.02)))
        if fit {
            ZStack {
                Image(uiImage: img).resizable().scaledToFill()
                    .frame(width: size.width, height: size.height)
                    .scaleEffect(1.18).blur(radius: 30)
                    .overlay(Color.black.opacity(0.25))
                    .clipped()
                Image(uiImage: img).resizable().scaledToFit()
                    .frame(width: size.width, height: size.height)
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        } else {
            Color.clear.overlay(alignment: fillTop1023 ? .top : .center) {
                Image(uiImage: img).resizable().aspectRatio(contentMode: .fill)
                    .allowsHitTesting(false)
            }
            .frame(width: size.width, height: size.height)
            .clipped()
        }
    }

    @ViewBuilder private var placeholder1023: some View {
        if bare1023 {
            Group {
                if phase1023 == 0 || healing1055 { ProgressView().controlSize(.small).tint(.white.opacity(0.6)) }
                else { Image(systemName: "film").font(.title3).foregroundStyle(.white.opacity(phase1023 == 1 ? 0.35 : 0.25)) }
            }
        } else {
            VStack(spacing: 6) {
                if phase1023 == 0 {
                    ProgressView().controlSize(.small).tint(.white.opacity(0.7))
                } else {
                    Image(systemName: phase1023 == 1 ? "exclamationmark.circle" : "film").font(.title2)
                }
                if !title.isEmpty {
                    Text(title).font(.caption.weight(.semibold)).multilineTextAlignment(.center)
                        .lineLimit(3).padding(.horizontal, 6)
                }
                if phase1023 == 1 {
                    // 1055 忙碌可见：自愈在跑显正在更新，冷却中明说已尝试稍后重试
                    if healing1055 {
                        HStack(spacing: 4) {
                            ProgressView().controlSize(.mini).tint(.white.opacity(0.7))
                            Text(healState1055.rescraping.contains(where: { healIDs1053.contains($0) }) ? "正在重新刮削海报…" : "正在更新海报…").font(.caption2).foregroundStyle(.white.opacity(0.75))
                        }
                    } else if healFailed1055 {
                        Text("海报更新失败，稍后自动重试").font(.caption2).foregroundStyle(.white.opacity(0.6))
                            .multilineTextAlignment(.center)
                    } else {
                        Text("图片加载失败").font(.caption2).foregroundStyle(.white.opacity(0.6))
                    }
                }
            }
            .foregroundStyle(.white.opacity(0.85))
            .padding(6)
        }
    }

    private func show1023(_ img: UIImage, _ u: URL) {
        if loadedURL == u, image != nil { phase1023 = 0; return }
        if image == nil {
            image = img; loadedURL = u
        } else {
            withAnimation(.easeOut(duration: 0.25)) { image = img; loadedURL = u }
        }
        phase1023 = 0
        onImage1040?(img)
    }

    /// 1030 hero 图校验：TMDB 竖海报档（w500/w780）解出横图 = 缓存串图/毒缓存，
    /// 删内存+磁盘副本重下一次；仍横图就原样交 fit 完整显示，不裁人。
    /// 本地 NFO/服务器图不校验（源文件本身可能是横图，fit 承接）。
    private func poison1030(_ img: UIImage, _ u: URL) -> Bool {
        hero1030 && (u.host ?? "").hasSuffix("tmdb.org") &&
            (u.absoluteString.contains("/w500/") || u.absoluteString.contains("/w780/")) &&
            img.size.width > img.size.height * 1.15
    }

    private func loadChecked1030(_ u: URL) async -> UIImage? {
        guard let img = await PosterCache.shared.load(u) else { return nil }
        guard poison1030(img, u) else { return img }
        await PosterCache.invalidate1030(u)
        if let again = await PosterCache.shared.load(u) { return again }
        return img
    }

    /// 1040 试一条链：成功上屏返回 true。fast 时先查任意档内存/磁盘缓存，
    /// 再并行竞速网络（attempts=1 快速定案），首个成功即上屏；
    /// 非 fast 保持严格按序（主图没失败前不拿下一档顶替）。
    private func tryChain1040(_ list: [URL]) async -> Bool {
        if fast1040 {
            for u in list {
                if let c = PosterCache.shared.cached(u) {
                    ScrapeFailures.shared.clear(.image(u)); show1023(c, u); return true
                }
            }
            let locals1040: [(Int, URL, UIImage?)] = await withTaskGroup(of: (Int, URL, UIImage?).self) { g in
                for (i, u) in list.enumerated() { g.addTask { (i, u, await PosterCache.shared.loadLocal(u)) } }
                var out: [(Int, URL, UIImage?)] = []
                for await r in g { out.append(r) }
                return out
            }
            if Task.isCancelled { return false }
            if let hit = locals1040.filter({ $0.2 != nil }).min(by: { $0.0 < $1.0 }), let img = hit.2 {
                ScrapeFailures.shared.clear(.image(hit.1)); show1023(img, hit.1); return true
            }
            let raced1040: (URL, UIImage)? = await withTaskGroup(of: (URL, UIImage?).self) { g in
                for u in list { g.addTask { (u, await PosterCache.shared.load(u, attempts1040: 2)) } }   // 1050 两路各试一次
                var found: (URL, UIImage)? = nil
                for await r in g {
                    if found == nil, let img = r.1 { found = (r.0, img); g.cancelAll() }
                }
                return found
            }
            if Task.isCancelled { return false }
            if let raced1040 {
                ScrapeFailures.shared.clear(.image(raced1040.0)); show1023(raced1040.1, raced1040.0); return true
            }
            for u in list { recordFail1040(u) }
            return false
        }
        for u in list {
            if Task.isCancelled { return false }
            if let img = await PosterCache.shared.load(u) {
                if Task.isCancelled { return false }
                ScrapeFailures.shared.clear(.image(u))
                show1023(img, u); return true
            }
            recordFail1040(u)
        }
        return false
    }

    /// 1050 全链失败/无图时报自愈：非 TMDB 图（网盘签名过期/local.hark 盘缺）
    /// 才有意义，TMDB 图失败是网络问题不触发重列目录。LibraryStore 再验一遍。
    /// 1053 M1/M2/M3：链首 TMDB 但兜底/成员有非 TMDB 死图也报（原链首
    /// TMDB 直接 return，backdrop/logo/合集成员死图永不自愈）；同一链
    /// 12 小时冷却过期后可重报（原 healSent 永久挡住，卡不重建永不重试）。
    private var healIDs1053: [String] {
        var seen = Set<String>(); var out: [String] = []
        for id in [healItemID1050].compactMap({ $0 }) + healItemIDs1053 where seen.insert(id).inserted { out.append(id) }
        return out
    }
    private var healing1055: Bool { healIDs1053.contains { healState1055.active.contains($0) } }
    private var healFailed1055: Bool { healIDs1053.contains { healState1055.failed.contains($0) } }
    private func requestHeal1050() {
        let ids = healIDs1053
        guard !ids.isEmpty else { return }
        if healSent1050 == chainID1026, let at = healSentAt1053,
           Date().timeIntervalSince(at) < 3600 { return }   // 1055 同链重报窗 12 小时→1 小时
        // 1055 TMDB 图全链失败也报：旧址可能已被 TMDB 删除/换图，
        // 自愈最后一环重新刮削刷新详情拿新址（网络问题则冷却后重试）。
        healSent1050 = chainID1026
        healSentAt1053 = Date()
        for id in ids { LibraryStore.shared.requestPosterHeal1050(id, confirmedDead1055: true) }   // 1055 全链真失败即触发，不等失败账攒满
    }
    /// 1053 M3 卡还在屏上时等冷却过期自动重报一次（视图消失即取消）。
    private func healCooldownRetry1053() async {
        let ids = healIDs1053
        guard !ids.isEmpty else { return }
        // 1064 停在当前页也重试：原任务启动时冷却还没记上（wait=0）
        // 直接返回，失败后冷却过期永不重报。改循环等：冷却中睡到
        // 过期、未进冷却每 30 秒复查，图上屏/视图消失即停。
        while !Task.isCancelled, image == nil {
            let wait1053 = ids.map { LibraryStore.shared.healCooldownRemaining1053($0) }.max() ?? 0
            if wait1053 > 0 {
                try? await Task.sleep(nanoseconds: UInt64((wait1053 + 2) * 1_000_000_000))
                guard !Task.isCancelled, image == nil else { return }
                healSent1050 = nil
                healSentAt1053 = nil
                requestHeal1050()
            } else {
                try? await Task.sleep(nanoseconds: 30_000_000_000)
            }
        }
    }

    private func recordFail1040(_ u: URL) {
        let host = (u.host ?? "").lowercased()
        if ["http", "https"].contains(u.scheme?.lowercased() ?? ""), host != "local.hark",
           !ScrapeFailures.shared.blocked(.image(u)) {
            ScrapeFailures.shared.fail(.image(u))
        }
    }

    private func load1023() async {
        let list = chain
        if (strict1028 || !fallbackChain1040.isEmpty) && !hero1030 {   // 1040 有最后兜底的卡走严格链，兜底不 interim 顶替
            // 1028 原口径：链首（原竖海报）先完整加载，成功即显示；
            // 只有链首真失败才轮到下一档兜底，不拿别的图先上屏顶掉海报。
            // 1034 原一遍定案：网络忙/预缓存抢带宽时一次失败就永久「图片加载失败」，
            // 格子不重建永不重试。改同 PosterImage 节奏在屏重试 3/8/20 秒，
            // 失败占位先显、成功即换图；失败账封禁不挡在屏卡（用户正看着）。
            let fallback = fallbackChain1040
            guard !list.isEmpty || !fallback.isEmpty else { image = nil; loadedURL = nil; phase1023 = 2; requestHeal1050(); return }
            var fallbackShown1040 = false
            for wait1034 in [0, 3, 8, 20] as [UInt64] {
                if wait1034 > 0 { try? await Task.sleep(nanoseconds: wait1034 * 1_000_000_000) }
                if Task.isCancelled { return }
                if await tryChain1040(list) { return }
                if Task.isCancelled { return }
                // 1040 主链全档真失败后才试最后兜底（横图进竖框 fit 完整显示）；
                // 兜底已上屏时后续轮次只重试主链，成功换回，不撤图不闪失败占位。
                if !fallbackShown1040, await tryChain1040(fallback) {
                    fallbackShown1040 = true
                    // 1064 主链（hero 横图/最近更新 backdrop）真失败、兜底
                    // 竖图上屏也报恢复：原兜底成功就不报，横图永远死着。
                    requestHeal1050()
                    continue
                }
                if Task.isCancelled { return }
                if !fallbackShown1040 { phase1023 = 1; requestHeal1050() }
            }
            return
        }
        guard !list.isEmpty else { image = nil; loadedURL = nil; phase1023 = 2; requestHeal1050(); return }
        if loadedURL == nil || !list.contains(loadedURL!) { phase1023 = 0 }
        // 第一遍：内存/磁盘按序找，低优先图先上屏（interim），链首命中直接完事
        var interim: URL?
        var interimIdx = list.count
        for (i, u) in list.enumerated() {
            if Task.isCancelled { return }
            if let c = PosterCache.shared.cached(u) {
                if poison1030(c, u) { await PosterCache.invalidate1030(u); continue }
                show1023(c, u)
                if i == 0 { return }
                interim = u; interimIdx = i; break
            }
            if let d = await PosterCache.shared.loadLocal(u) {
                if Task.isCancelled { return }
                if poison1030(d, u) { await PosterCache.invalidate1030(u); continue }
                show1023(d, u)
                if i == 0 { return }
                interim = u; interimIdx = i; break
            }
        }
        // 第二遍：网络按序补；已有 interim 只试它之前更高优先的，不拿更低优先的换掉它
        for u in list.prefix(interimIdx) {
            if Task.isCancelled { return }
            if let c = PosterCache.shared.cached(u), !poison1030(c, u) { show1023(c, u); return }
            // 本地假 URL / 非 http：盘上没有就下一张，不发必失败请求、不记账
            let host = (u.host ?? "").lowercased()
            guard ["http", "https"].contains(u.scheme?.lowercased() ?? ""), host != "local.hark" else { continue }
            // 1034 失败账封禁只挡后台自动活，不挡在屏卡：原封禁期整卡跳过加载
            // 直接失败占位，网络恢复了也不试（1033 横版卡/类型卡底全失败）。
            if let img = await loadChecked1030(u) {
                if Task.isCancelled { return }
                show1023(img, u); return
            }
            if !Task.isCancelled { ScrapeFailures.shared.fail(.image(u)) }
        }
        if hero1030 {
            // 1030 原 PosterImage 节奏：兜底图（backdrop）已上屏也不定案，
            // 高优先竖海报 3/8/20 秒后重试，成功交叉换回；全失败才保留兜底。
            let targets1030: [URL] = Array(list.prefix(interimIdx))
            for wait1030 in [3, 8, 20] as [UInt64] {
                if targets1030.isEmpty { break }
                try? await Task.sleep(nanoseconds: wait1030 * 1_000_000_000)
                if Task.isCancelled { return }
                for u in targets1030 {
                    if Task.isCancelled { return }
                    if let img = await loadChecked1030(u) {
                        if Task.isCancelled { return }
                        show1023(img, u); return
                    }
                }
            }
            if interim != nil { requestHeal1050(); return }   // 1064 hero 主图死、兜底上屏也进恢复
            if Task.isCancelled { return }
            phase1023 = 1
            requestHeal1050()   // 1064 hero 全失败原漏报
            return
        }
        if interim != nil { requestHeal1050(); return }   // 兜底图已上屏不撤图；1064 高优先死图仍报恢复
        if Task.isCancelled { return }
        phase1023 = 1
        requestHeal1050()
        if let l = loadedURL, !list.contains(l) { image = nil; loadedURL = nil }
        // 1034 同 strict：在屏重试 3/8/20 秒，成功换图，不一遍定案永久占位。
        for wait1034 in [3, 8, 20] as [UInt64] {
            try? await Task.sleep(nanoseconds: wait1034 * 1_000_000_000)
            if Task.isCancelled { return }
            for u in list {
                if Task.isCancelled { return }
                let host = (u.host ?? "").lowercased()
                guard ["http", "https"].contains(u.scheme?.lowercased() ?? ""), host != "local.hark" else { continue }
                if let img = await loadChecked1030(u) {
                    if Task.isCancelled { return }
                    ScrapeFailures.shared.clear(.image(u))
                    show1023(img, u); return
                }
            }
        }
    }
}

// MARK: - Groupings


struct Bucket: Identifiable, Hashable {
    var id: String { name }
    var name: String
    var items: [LibraryItem]
}

enum ShelfRoute: Hashable {
    case items(String, [String])          // title, item ids
    case buckets(String, [Bucket])
    case bl
    case marvel
    case disney
    case nick
    case cn
    case short
    case collection(String, [String])     // TMDB movie collection: name, item ids
    case music
    case brand(Groupings.Studio)          // 1.23.41 品牌专属页
}

struct ContinueEntry: Identifiable {
    var id: String { file.id }
    var item: LibraryItem
    var file: LibraryFile
    var ms: Int32
    var total: Int32
    var at: Date
}

enum Groupings {
    static func isDoc(_ i: LibraryItem) -> Bool { (i.genres ?? []).contains { $0.contains("纪录") || $0 == "Documentary" } }
    static func isVariety(_ i: LibraryItem) -> Bool { (i.genres ?? []).contains { ["真人秀", "脱口秀", "Reality", "Talk"].contains($0) } }
    static func isAnimation(_ i: LibraryItem) -> Bool { (i.genres ?? []).contains { $0 == "动画" || $0 == "Animation" || $0 == "動畫" } }

    /// 首页分类。用户长按 / 详情页 ⋯ 手动指定的分类优先，其次自动判断。
    enum Category: String, CaseIterable {
        case movie, animeMovie, tv, marvel, disney, nick, cn, shortDrama, anime, variety, doc, concert, bl, other
        // 1.23.41 品牌
        case muppets, snoopy, netflix, hbo, dc, dreamworks, ghibli
        case disneyplus     // 1.23.44
        var name: String {
            switch self {
            case .movie: "电影"; case .animeMovie: "动画电影"; case .tv: "电视剧"; case .anime: "动画"
            case .variety: "综艺"; case .doc: "纪录片"; case .bl: "BL"; case .other: "其他"
            case .shortDrama: "短剧漫剧"; case .concert: "演唱会"; case .marvel: "漫威"; case .disney: "迪斯尼"; case .nick: "尼克频道"; case .cn: "CN卡通"
            case .muppets: "布偶"; case .snoopy: "史努比"; case .netflix: "Netflix"; case .hbo: "HBO"; case .dc: "DC"; case .dreamworks: "梦工厂"; case .ghibli: "吉卜力"; case .disneyplus: "Disney+"
            }
        }
        var icon: String {
            switch self {
            case .movie: "film"; case .animeMovie: "sparkles.tv"; case .tv: "tv"; case .anime: "sparkles"
            case .variety: "music.mic"; case .doc: "globe.asia.australia"; case .bl: "heart"; case .other: "square.grid.2x2"
            case .shortDrama: "iphone"; case .concert: "music.note"; case .marvel: "bolt.shield"; case .disney: "wand.and.stars"; case .nick: "star.bubble"; case .cn: "tortoise"
            case .muppets: "theatermasks"; case .snoopy: "pawprint"; case .netflix: "play.tv"; case .hbo: "tv.and.mediabox"; case .dc: "shield.lefthalf.filled"; case .dreamworks: "moon.stars"; case .ghibli: "wind"; case .disneyplus: "plus.rectangle"
            }
        }
    }
    private static let catKey = "lib.category"
    // In-memory copies: reading UserDefaults per item per rebuild was a big part of the scan-time lag.
    nonisolated(unsafe) private static var catCache: [String: String]?
    nonisolated(unsafe) private static var blCache: [String: String]?
    nonisolated(unsafe) private static var autoMemo: [String: (String, Category)] = [:]
    private static let memoLock = NSLock()
    private static func catDict() -> [String: String] {
        memoLock.lock(); defer { memoLock.unlock() }
        if let c = catCache { return c }
        let c = (UserDefaults.standard.dictionary(forKey: catKey) as? [String: String]) ?? [:]
        catCache = c; return c
    }
    private static func blDict() -> [String: String] {
        memoLock.lock(); defer { memoLock.unlock() }
        if let c = blCache { return c }
        let c = (UserDefaults.standard.dictionary(forKey: blSubKey) as? [String: String]) ?? [:]
        blCache = c; return c
    }
    // 1.23.72 冷启动：自动分类结果存盘，下次启动直接用（以前每次启动 9000 多部片重跑一遍正则，首页空 2～3 秒）
    private static var memoURL: URL { FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("autocat.json") }
    nonisolated static func loadMemo() {
        guard let d = try? Data(contentsOf: memoURL), let m = try? JSONDecoder().decode([String: [String]].self, from: d) else { return }
        var out: [String: (String, Category)] = [:]
        for (k, v) in m where v.count == 2 { if let c = Category(rawValue: v[1]) { out[k] = (v[0], c) } }
        memoLock.lock(); if autoMemo.isEmpty { autoMemo = out } else { autoMemo.merge(out) { a, _ in a } }; memoLock.unlock()
    }
    nonisolated static func saveMemo() {
        memoLock.lock(); let m = autoMemo; memoLock.unlock()
        guard !m.isEmpty else { return }
        let enc = m.mapValues { [$0.0, $0.1.rawValue] }
        let url = memoURL
        DispatchQueue.global(qos: .utility).async { if let d = try? JSONEncoder().encode(enc) { try? d.write(to: url, options: .atomic) } }
    }
    static func invalidateCaches() {
        memoLock.lock(); catCache = nil; blCache = nil; disneyCache = nil; studioCache = [:]; autoMemo = [:]; memoLock.unlock()
    }

    // MARK: 1.23.34 合集归厂牌：同一个 TMDB 合集里过半（按库里有的片算）归某厂牌时，整个合集都归它
    nonisolated(unsafe) private static var collStudio: [Int: Category] = [:]
    nonisolated(unsafe) private static var collVersion = 0
    /// 1.23.63：纯计算（正则多），可在后台线程跑；以前在主线程每次片库变化都全量跑一遍，扫描时卡、发烫。
    static func computeCollections(_ items: [LibraryItem]) -> [Int: Category] {
        var votes: [Int: [Category: Int]] = [:]
        var total: [Int: Int] = [:]
        for it in items {
            guard let c = it.collectionId else { continue }
            total[c, default: 0] += 1
            let s: Category?
            if let o = categoryOverride(it.id), Studio.brands.contains(where: { $0.category == o }) { s = o }
            else { s = autoBrand(it)?.category }
            if let s { votes[c, default: [:]][s, default: 0] += 1 }
        }
        var m: [Int: Category] = [:]
        for (c, v) in votes {
            guard let best = v.max(by: { $0.value < $1.value }), best.value * 2 > (total[c] ?? 0) else { continue }
            m[c] = best.key
        }
        return m
    }
    @MainActor static func applyCollections(_ m: [Int: Category]) {
        memoLock.lock()
        let same = m == collStudio
        if !same { collStudio = m; collVersion += 1; autoMemo = [:] }
        memoLock.unlock()
        if !same { MenuGate.post(.categoryChanged) }
    }
    private static func collectionCategory(_ i: LibraryItem) -> Category? {
        guard let c = i.collectionId else { return nil }
        memoLock.lock(); defer { memoLock.unlock() }
        return collStudio[c]
    }
    static func categoryOverride(_ id: String) -> Category? {
        catDict()[id].flatMap(Category.init(rawValue:))
    }
    @MainActor static func setCategory(_ ids: [String], _ c: Category?) {
        var d = (UserDefaults.standard.dictionary(forKey: catKey) as? [String: String]) ?? [:]
        for id in ids { d[id] = c?.rawValue }
        UserDefaults.standard.set(d, forKey: catKey)
        invalidateCaches()
        NotificationCenter.default.post(name: .categoryChanged, object: nil)
        NotificationCenter.default.post(name: .userMoved, object: nil)
    }
    @MainActor static func setCategory(_ id: String, _ c: Category?) {
        var d = (UserDefaults.standard.dictionary(forKey: catKey) as? [String: String]) ?? [:]
        d[id] = c?.rawValue
        UserDefaults.standard.set(d, forKey: catKey)
        invalidateCaches()
        NotificationCenter.default.post(name: .categoryChanged, object: nil)
        NotificationCenter.default.post(name: .userMoved, object: nil)
    }
    /// BL 子分类：电影 / 电视剧 / 短剧 / 动画 / 综艺
    // MARK: region sub-tabs

    enum Region: String { case cn, hk, tw, jp, kr, th, west, sea, other, us, gb }

    // MARK: 1.23.44 主页「电视剧」地区：国产 / 港台 / 美剧 / 英剧 / 日剧 / 韩剧 / 泰剧 / 其他
    enum TVRegion: String, CaseIterable {
        case cn, gat, us, gb, jp, kr, th, other
        var name: String {
            switch self { case .cn: "国产"; case .gat: "港台"; case .us: "美剧"; case .gb: "英剧"; case .jp: "日剧"; case .kr: "韩剧"; case .th: "泰剧"; case .other: "其他" }
        }
        var region: Region {
            switch self { case .cn: .cn; case .gat: .hk; case .us: .us; case .gb: .gb; case .jp: .jp; case .kr: .kr; case .th: .th; case .other: .other }
        }
    }
    private static let tvRegionKey = "lib.tvregion"
    nonisolated(unsafe) private static var tvRegionCache: [String: String]?
    static func tvRegionOverride(_ id: String) -> TVRegion? {
        memoLock.lock()
        if tvRegionCache == nil { tvRegionCache = (UserDefaults.standard.dictionary(forKey: tvRegionKey) as? [String: String]) ?? [:] }
        let v = tvRegionCache?[id]
        memoLock.unlock()
        return v.flatMap(TVRegion.init(rawValue:))
    }
    @MainActor static func setTVRegion(_ ids: [String], _ r: TVRegion?) {
        var d = (UserDefaults.standard.dictionary(forKey: tvRegionKey) as? [String: String]) ?? [:]
        for id in ids { d[id] = r?.rawValue }
        UserDefaults.standard.set(d, forKey: tvRegionKey)
        memoLock.lock(); tvRegionCache = d; memoLock.unlock()
        NotificationCenter.default.post(name: .categoryChanged, object: nil)
    }
    private static let tvPathRegex: [(TVRegion, NSRegularExpression)] = [
        (.cn, try! NSRegularExpression(pattern: "国产剧|國產劇|大陆剧|大陸劇|内地剧|内地劇")),
        (.gat, try! NSRegularExpression(pattern: "港剧|港劇|台剧|台劇|港台剧|TVB")),
        (.us, try! NSRegularExpression(pattern: "美剧|美劇")),
        (.gb, try! NSRegularExpression(pattern: "英剧|英劇")),
        (.jp, try! NSRegularExpression(pattern: "日剧|日劇")),
        (.kr, try! NSRegularExpression(pattern: "韩剧|韓劇")),
        (.th, try! NSRegularExpression(pattern: "泰剧|泰劇")),
    ]
    /// 手动 > TMDB origin_country（多国取第一个）> 原始语言 > 路径关键词
    static func tvRegion(_ i: LibraryItem) -> TVRegion {
        if let o = tvRegionOverride(i.id) { return o }
        if let c = i.regions?.first {
            switch c {
            case "CN": return .cn
            case "HK", "TW", "MO": return .gat
            case "US": return .us
            case "GB": return .gb
            case "JP": return .jp
            case "KR": return .kr
            case "TH": return .th
            default: return .other
            }
        }
        switch i.lang ?? "" {
        case "zh": return .cn
        case "cn", "yue": return .gat
        case "ja": return .jp
        case "ko": return .kr
        case "th": return .th
        default: break
        }
        for f in i.files.prefix(3) {
            let s = f.file.path.contains("/") ? f.file.path : f.file.name
            for (r, re) in tvPathRegex where re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil { return r }
        }
        return .other
    }
    /// 子标签用的地区：主页「电视剧」走 tvRegion，其他页面照旧
    static func region(_ i: LibraryItem, title: String) -> Region {
        (title == "电视剧" || title.hasSuffix(" · 剧集")) ? tvRegion(i).region : region(i)
    }
    private static let westCodes: Set<String> = ["US", "GB", "CA", "AU", "NZ", "IE", "FR", "DE", "IT", "ES", "PT", "NL", "BE", "LU", "CH", "AT",
        "SE", "NO", "DK", "FI", "IS", "PL", "CZ", "SK", "HU", "RO", "BG", "GR", "HR", "SI", "RS", "UA", "RU", "EE", "LV", "LT", "MT", "CY", "BY"]
    private static let seaCodes: Set<String> = ["TH", "VN", "PH", "MY", "SG", "ID", "MM", "KH", "LA", "BN", "TL"]
    private static func region(code c: String) -> Region? {
        switch c {
        case "CN": return .cn
        case "HK", "MO": return .hk
        case "TW": return .tw
        case "JP": return .jp
        case "KR": return .kr
        case "TH": return .th
        default: return westCodes.contains(c) ? .west : seaCodes.contains(c) ? .sea : nil
        }
    }
    static func region(_ i: LibraryItem) -> Region {
        if let c = i.regions?.first { return region(code: c) ?? .other }
        switch i.lang ?? "" {
        case "zh", "cn": return .cn
        case "yue": return .hk
        case "ja": return .jp
        case "ko": return .kr
        case "en", "fr", "de", "it", "es", "pt", "nl", "sv", "no", "da", "fi", "pl", "ru": return .west
        case "th": return .th
        case "vi", "id", "ms", "tl": return .sea
        default: return .other
        }
    }
    /// Sub-tabs for a category grid, by its title.
    static func regionTabs(_ title: String) -> [(String, Set<Region>)]? {
        // 1.23.54：品牌页「xx · 剧集」的全部页按地区分（规则同主页电视剧）
        if title.hasSuffix(" · 剧集") { return regionTabs("电视剧") }
        switch title {
        case "电影":
            return [("华语电影", [.cn, .hk, .tw]), ("日韩电影", [.jp, .kr]), ("欧美电影", [.west]), ("东南亚电影", [.th, .sea]), ("其他", [.other])]
        case "动画电影":
            return [("华语电影", [.cn, .hk, .tw]), ("日韩电影", [.jp, .kr]), ("欧美电影", [.west]), ("其他", [.th, .sea, .other])]
        case "电视剧":
            return TVRegion.allCases.map { r -> (String, Set<Region>) in (r.name, Set([r.region])) }
        case "动画":
            return [("华语动漫", [.cn, .hk, .tw]), ("日韩动漫", [.jp, .kr]), ("欧美动漫", [.west]), ("其他动漫", [.th, .sea, .other])]
        case "综艺":
            return [("大陆综艺", [.cn]), ("港台综艺", [.hk, .tw]), ("韩国综艺", [.kr]), ("日本综艺", [.jp]),
                    ("欧美综艺", [.west]), ("东南亚综艺", [.th, .sea]), ("其他综艺", [.other])]
        case "纪录片":
            return [("华语纪录片", [.cn, .hk, .tw]), ("日韩纪录片", [.jp, .kr]), ("欧美纪录片", [.west]), ("其他纪录片", [.th, .sea, .other])]
        default: return nil
        }
    }

    enum BLSub: String, CaseIterable {
        case movie, tv, short, anime, variety, micro
        var name: String {
            switch self { case .movie: "电影"; case .tv: "电视剧"; case .short: "短剧"; case .anime: "动画"; case .variety: "综艺"; case .micro: "微电影" }
        }
    }
    private static let blSubKey = "lib.blsub"
    static func blSubOverride(_ id: String) -> BLSub? {
        blDict()[id].flatMap(BLSub.init(rawValue:))
    }
    static func autoBLSub(_ i: LibraryItem) -> BLSub {
        // 微电影: tagged in title/folder or by Douban/TMDB genre "短片".
        let hay = i.title + (i.originalTitle ?? "") + (i.files.first?.file.path ?? "")
        if !i.isTV, isMicroFilm(i, hay) { return .micro }
        switch autoCategory(i, ignoreBL: true) {
        case .shortDrama: return .short
        case .anime, .animeMovie: return .anime
        case .variety: return .variety
        case .tv: return .tv
        case .doc: return i.isTV ? .tv : .movie
        default: return i.isTV ? .tv : .movie
        }
    }
    static func blSub(_ i: LibraryItem) -> BLSub { blSubOverride(i.id) ?? FolderRules.blSub(i) ?? autoBLSub(i) }
    /// TMDB has no 短片 genre, so besides the name / Douban genre also: TMDB keyword "short film" or runtime ≤ 50 min.
    private static func isMicroFilm(_ i: LibraryItem, _ hay: String) -> Bool {
        if hay.contains("微电影") || hay.contains("短片") || hay.localizedCaseInsensitiveContains("short film") { return true }
        if (i.dbGenres ?? []).contains("短片") || (i.genres ?? []).contains("短片") { return true }
        let kw = i.keywords ?? []
        if kw.contains("short film") || kw.contains("short") { return true }
        if let rt = kw.first(where: { $0.hasPrefix("rt:") }).flatMap({ Int($0.dropFirst(3)) }), rt > 0, rt <= 50 { return true }
        return false
    }
    @MainActor static func setBLSub(_ ids: [String], _ c: BLSub?) {
        var d = (UserDefaults.standard.dictionary(forKey: blSubKey) as? [String: String]) ?? [:]
        for id in ids { d[id] = c?.rawValue }
        UserDefaults.standard.set(d, forKey: blSubKey)
        // moving into a BL sub-category also puts the item in BL
        if c != nil {
            var cd = (UserDefaults.standard.dictionary(forKey: catKey) as? [String: String]) ?? [:]
            for id in ids { cd[id] = Category.bl.rawValue }
            UserDefaults.standard.set(cd, forKey: catKey)
        }
        invalidateCaches()
        NotificationCenter.default.post(name: .categoryChanged, object: nil)
    }

    // MARK: 迪斯尼 (Disney / Pixar productions) with sub-tabs 电影 / 电视剧 / 动画

    enum DisneySub: String, CaseIterable {
        case movie, animeMovie, tv, anime, short, ai, manga
        case variety, talk, doc, kids      // 1.23.54 品牌页电视剧再分
        var name: String {
            switch self {
            case .movie: "电影"; case .animeMovie: "动画电影"; case .tv: "电视剧"; case .anime: "动画"
            case .short: "短剧"; case .ai: "AI剧"; case .manga: "漫剧"
            case .variety: "综艺真人秀"; case .talk: "脱口秀"; case .doc: "纪录片"; case .kids: "少儿"
            }
        }
    }
    private static let disneySubKey = "lib.disneysub"
    nonisolated(unsafe) private static var disneyCache: [String: String]?
    private static func disneyDict() -> [String: String] {
        memoLock.lock(); defer { memoLock.unlock() }
        if let c = disneyCache { return c }
        let c = (UserDefaults.standard.dictionary(forKey: disneySubKey) as? [String: String]) ?? [:]
        disneyCache = c; return c
    }
    static func autoDisneySub(_ i: LibraryItem) -> DisneySub {
        switch autoCategory(i, ignoreBL: true) {
        case .animeMovie: return i.isTV ? .anime : .animeMovie
        case .anime: return i.isTV ? .anime : .animeMovie
        default: return i.isTV ? .tv : .movie
        }
    }
    static func disneySub(_ i: LibraryItem) -> DisneySub {
        if let s = disneyDict()[i.id].flatMap(DisneySub.init(rawValue:)), Studio.disney.subs.contains(s) { return s }
        if let s = FolderRules.studioSub(i) { return tvKind(i, s) }
        return tvKind(i, autoDisneySub(i))
    }
    /// 1.23.54：品牌页的「电视剧」按 TMDB / 豆瓣类型再分：少儿 → 纪录片 → 脱口秀 → 综艺真人秀，都不是才算剧集
    static func tvKind(_ i: LibraryItem, _ s: DisneySub) -> DisneySub {
        guard s == .tv else { return s }
        let g = ((i.genres ?? []) + (i.dbGenres ?? [])).joined(separator: "|")
        if g.isEmpty { return .tv }
        if g.contains("儿童") || g.contains("少儿") || g.contains("Kids") { return .kids }
        if g.contains("纪录") || g.contains("Documentary") { return .doc }
        if g.contains("脱口秀") || g.contains("Talk") { return .talk }
        if g.contains("真人秀") || g.contains("综艺") || g.contains("Reality") { return .variety }
        return .tv
    }
    @MainActor static func setDisneySub(_ ids: [String], _ c: DisneySub?) {
        var d = (UserDefaults.standard.dictionary(forKey: disneySubKey) as? [String: String]) ?? [:]
        for id in ids { d[id] = c?.rawValue }
        UserDefaults.standard.set(d, forKey: disneySubKey)
        if c != nil {      // moving into a 迪斯尼 sub-category also puts the item in 迪斯尼
            var cd = (UserDefaults.standard.dictionary(forKey: catKey) as? [String: String]) ?? [:]
            for id in ids { cd[id] = Category.disney.rawValue }
            UserDefaults.standard.set(cd, forKey: catKey)
        }
        memoLock.lock(); disneyCache = nil; memoLock.unlock()
        invalidateCaches()
        NotificationCenter.default.post(name: .categoryChanged, object: nil)
    }
    // MARK: Nickelodeon / CN卡通 — same page as 迪斯尼 (ItemGridView disney mode), each with its own sub-tabs

    enum Studio: String {
        case disney, nick, cn, short, marvel
        case muppets, snoopy, netflix, hbo, dc, dreamworks, ghibli      // 1.23.41
        case disneyplus                                                 // 1.23.44
        /// 首页品牌 logo 一排的顺序（用户定）
        static let brands: [Studio] = [.disney, .disneyplus, .muppets, .snoopy, .marvel, .nick, .cn, .netflix, .hbo, .dc, .dreamworks, .ghibli]
        init?(category c: Category) {
            switch c {
            case .marvel: self = .marvel; case .disney: self = .disney; case .nick: self = .nick; case .cn: self = .cn; case .shortDrama: self = .short
            case .muppets: self = .muppets; case .snoopy: self = .snoopy; case .netflix: self = .netflix; case .hbo: self = .hbo
            case .dc: self = .dc; case .dreamworks: self = .dreamworks; case .ghibli: self = .ghibli; case .disneyplus: self = .disneyplus
            default: return nil
            }
        }
        var category: Category {
            switch self {
            case .marvel: .marvel; case .disney: .disney; case .nick: .nick; case .cn: .cn; case .short: .shortDrama
            case .muppets: .muppets; case .snoopy: .snoopy; case .netflix: .netflix; case .hbo: .hbo; case .dc: .dc; case .dreamworks: .dreamworks; case .ghibli: .ghibli; case .disneyplus: .disneyplus
            }
        }
        var name: String { category.name }
        var logo: String {
            switch self {
            case .short: "brand-duanju-clear"
            case .marvel: "logo-marvel"; case .disney: "logo-disney"; case .nick: "logo-nick"; case .cn: "logo-cn"
            case .muppets: "logo-muppets"; case .snoopy: "logo-snoopy"; case .netflix: "logo-netflix"; case .hbo: "logo-hbo"
            case .dc: "logo-dc"; case .dreamworks: "logo-dreamworks"; case .ghibli: "logo-ghibli"; case .disneyplus: "logo-disneyplus"
            }
        }
        /// 专属页顶部渐变色
        var tint: Color {
            switch self {
            case .disney: Color(red: 0.07, green: 0.18, blue: 0.45)
            case .muppets: Color(red: 0.20, green: 0.45, blue: 0.18)
            case .snoopy: Color(red: 0.85, green: 0.62, blue: 0.10)
            case .marvel: Color(red: 0.70, green: 0.08, blue: 0.10)
            case .nick: Color(red: 0.95, green: 0.45, blue: 0.05)
            case .cn: Color(red: 0.25, green: 0.25, blue: 0.25)
            case .netflix: Color(red: 0.55, green: 0.03, blue: 0.05)
            case .hbo: Color(red: 0.30, green: 0.18, blue: 0.55)
            case .dc: Color(red: 0.05, green: 0.30, blue: 0.70)
            case .dreamworks: Color(red: 0.15, green: 0.35, blue: 0.65)
            case .ghibli: Color(red: 0.20, green: 0.50, blue: 0.62)
            case .short: Color(red: 0.45, green: 0.20, blue: 0.40)
            case .disneyplus: Color(red: 0.04, green: 0.22, blue: 0.40)
            }
        }
        var subs: [DisneySub] {
            switch self {
            // 1.23.40（用户要求）：漫威、迪斯尼、尼克、CN 统一为 电影 / 动画电影 / 动画 / 电视剧
            // 1.23.54（用户要求）：电视剧再分出 综艺真人秀 / 脱口秀 / 纪录片 / 少儿，各自一行，和剧集平级
            case .disney, .nick, .cn, .marvel, .muppets, .snoopy, .netflix, .hbo, .dc, .dreamworks, .ghibli, .disneyplus: [.movie, .animeMovie, .anime, .tv, .variety, .talk, .doc, .kids]
            case .short: [.short, .ai, .manga]
            }
        }
        func subName(_ s: DisneySub) -> String { s == .tv && self != .short ? "剧集" : s.name }      // 1.23.54：品牌页叫「剧集」
        fileprivate var subKey: String { "lib.\(rawValue)sub" }
    }
    nonisolated(unsafe) private static var studioCache: [String: [String: String]] = [:]
    private static func studioDict(_ st: Studio) -> [String: String] {
        memoLock.lock(); defer { memoLock.unlock() }
        if let c = studioCache[st.subKey] { return c }
        let c = (UserDefaults.standard.dictionary(forKey: st.subKey) as? [String: String]) ?? [:]
        studioCache[st.subKey] = c; return c
    }
    static func studioSub(_ i: LibraryItem, _ st: Studio) -> DisneySub {
        if st == .disney { return disneySub(i) }
        if let s = studioDict(st)[i.id].flatMap(DisneySub.init(rawValue:)), st.subs.contains(s) { return s }
        if st == .short { return autoShortSub(i) }
        if let s = FolderRules.studioSub(i), st.subs.contains(s) { return tvKind(i, s) }
        // 动画 = animated series only; animated films go to 动画电影 (user, 2026-11-28)
        if isAnimation(i) { return i.isTV ? .anime : .animeMovie }
        return i.isTV ? tvKind(i, .tv) : .movie
    }
    @MainActor static func setStudioSub(_ ids: [String], _ c: DisneySub?, _ st: Studio) {
        if st == .disney { setDisneySub(ids, c); return }
        var d = (UserDefaults.standard.dictionary(forKey: st.subKey) as? [String: String]) ?? [:]
        for id in ids { d[id] = c?.rawValue }
        UserDefaults.standard.set(d, forKey: st.subKey)
        if c != nil {
            var cd = (UserDefaults.standard.dictionary(forKey: catKey) as? [String: String]) ?? [:]
            for id in ids { cd[id] = st.category.rawValue }
            UserDefaults.standard.set(cd, forKey: catKey)
        }
        memoLock.lock(); studioCache[st.subKey] = nil; memoLock.unlock()
        invalidateCaches()
        NotificationCenter.default.post(name: .categoryChanged, object: nil)
    }
    // 短剧漫剧 子分类：短剧（真人）/ AI剧（AI 生成）/ 漫剧（动漫短剧）。名字或文件夹里带「漫」的归漫剧（含 AI漫剧），
    // 带 AI 标记的归 AI剧，其余是真人短剧；长按或多选可手动改。
    private static let mangaShortRegex = try! NSRegularExpression(pattern: "漫剧|漫劇|动态漫|動態漫|动漫短剧|動漫短劇|漫画剧|漫畫劇|沙雕动画|沙雕動畫", options: [.caseInsensitive])
    private static let aiShortRegex = try! NSRegularExpression(pattern: "AI ?(短剧|短劇|剧|劇|真人|生成|制作|製作)|AIGC|(^|/)AI(/|$)|人工智能(短剧|生成)", options: [.caseInsensitive])
    static func autoShortSub(_ i: LibraryItem) -> DisneySub {
        if matches(i, mangaShortRegex) || isAnimation(i) || (i.dbGenres ?? []).contains("动画") { return .manga }
        if matches(i, aiShortRegex) { return .ai }
        return .short
    }
    /// TMDB companies / networks, or the studio's name in the drive path.
    private static let nickStudios: [String] = ["nickelodeon", "nick jr", "nicktoons", "nick at nite", "nick studios", "teennick"]
    private static let nickRegex = try! NSRegularExpression(pattern: "nickelodeon|尼克儿童|尼克国际|nicktoons|nick ?jr", options: [.caseInsensitive])
    private static let cnStudios: [String] = ["cartoon network", "cartoonito", "adult swim", "williams street"]
    private static let cnRegex = try! NSRegularExpression(pattern: "cartoon ?network|卡通频道|卡通網絡|卡通网络", options: [.caseInsensitive])
    /// 制作公司 / 播出频道：TMDB 详情里的 net: 关键词，加上 Emby / Jellyfin 服务器给的 Studios（1.23.34）
    static func nets(_ i: LibraryItem) -> [String] {
        var out = (i.keywords ?? []).filter { $0.hasPrefix("net:") }
        for f in i.files.prefix(3) {
            if let s = f.file.meta["studios"] { out += s.split(separator: "|").map { "net:" + $0.lowercased() } }
        }
        return out
    }
    private static func autoStudio(_ i: LibraryItem, _ names: [String], _ re: NSRegularExpression) -> Bool {
        if nets(i).contains(where: { k in names.contains { k.contains($0) } }) { return true }
        for f in i.files.prefix(3) {
            let s = f.file.path.contains("/") ? f.file.path : f.file.name
            if re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil { return true }
        }
        return false
    }
    private static func autoNick(_ i: LibraryItem) -> Bool { autoStudio(i, nickStudios, nickRegex) }
    /// 1.23.36 漫威：Marvel Studios / Entertainment / Animation / Television 出品（含索尼蜘蛛侠、福斯 X 战警等），或网盘路径里有「漫威 / Marvel」
    private static let marvelStudios: [String] = ["marvel studios", "marvel entertainment", "marvel enterprises", "marvel animation", "marvel television", "marvel knights", "marvel productions"]
    private static let marvelRegex = try! NSRegularExpression(pattern: "漫威|marvel", options: [.caseInsensitive])
    private static func autoMarvel(_ i: LibraryItem) -> Bool { autoStudio(i, marvelStudios, marvelRegex) }
    private static func autoCN(_ i: LibraryItem) -> Bool { autoStudio(i, cnStudios, cnRegex) }

    /// TMDB production companies / networks (stored as "net:<name>" keywords). Disney+ alone is not enough:
    /// it also carries Marvel, Star Wars and Korean dramas that Disney didn't make.
    private static let disneyStudios: [String] = [
        "walt disney pictures", "walt disney animation", "walt disney productions", "walt disney television", "walt disney feature",
        "disney television animation", "disneytoon", "disney channel", "disney junior", "disney xd", "disney jr",
        "disney pictures", "disney animation", "disney+ original", "pixar",
        // 1.23.34（1.23.41 起 Muppets Studio 归「布偶」）
        "disneynature", "touchstone pictures", "hollywood pictures", "walt disney studios",
    ]
    /// 布偶（Muppets）系列：连 1979、1981 年 ITC / Henson 出品的老片也算迪斯尼（用户要求）；Fraggle Rock、芝麻街不算
    private static let muppetRegex = try! NSRegularExpression(pattern: "muppet", options: [.caseInsensitive])
    private static let notMuppetRegex = try! NSRegularExpression(pattern: "fraggle|sesame|芝麻街|摩登原始|布偶奇谭", options: [.caseInsensitive])
    private static func isMuppets(_ i: LibraryItem, _ nets: [String]) -> Bool {
        let text = [i.title, i.originalTitle ?? "", i.collectionName ?? ""].joined(separator: " ")
        let r = NSRange(text.startIndex..., in: text)
        if notMuppetRegex.firstMatch(in: text, range: r) != nil { return false }
        if muppetRegex.firstMatch(in: text, range: r) != nil { return true }
        // 中文名「布偶…」+ Jim Henson 出品
        return text.contains("布偶") && nets.contains { $0.contains("jim henson") || $0.contains("henson associates") }
    }

    // MARK: 1.23.41 新品牌：布偶、史努比、Netflix、HBO、DC、梦工厂、吉卜力
    private static func pathMatches(_ i: LibraryItem, _ re: NSRegularExpression) -> Bool {
        for f in i.files.prefix(3) {
            let s = f.file.path.contains("/") ? f.file.path : f.file.name
            if re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil { return true }
        }
        return false
    }
    private static let muppetPathRegex = try! NSRegularExpression(pattern: "布偶|muppet", options: [.caseInsensitive])
    private static func autoMuppets(_ i: LibraryItem) -> Bool {
        let ns = nets(i)
        let text = [i.title, i.originalTitle ?? "", i.collectionName ?? ""].joined(separator: " ")
        if notMuppetRegex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil { return false }
        if ns.contains(where: { $0.contains("muppets studio") || $0.contains("muppet") }) { return true }
        if (i.keywords ?? []).contains(where: { $0 == "muppet" || $0 == "muppets" || $0 == "the muppets" }) { return true }
        if isMuppets(i, ns) { return true }
        return pathMatches(i, muppetPathRegex) && !pathMatches(i, notMuppetRegex)
    }
    private static let snoopyStudios = ["peanuts worldwide", "lee mendelson", "united feature syndicate", "united features syndicate"]
    private static let snoopyRegex = try! NSRegularExpression(pattern: "snoopy|史努比|花生漫画|花生漫畫|charlie brown|查理·?布朗", options: [.caseInsensitive])
    private static func autoSnoopy(_ i: LibraryItem) -> Bool {
        if nets(i).contains(where: { k in snoopyStudios.contains { k.contains($0) } }) { return true }
        if (i.keywords ?? []).contains(where: { $0 == "peanuts" || $0 == "snoopy" || $0 == "charlie brown" }) { return true }
        let text = [i.title, i.originalTitle ?? "", i.collectionName ?? ""].joined(separator: " ")
        if snoopyRegex.firstMatch(in: text, range: NSRange(text.startIndex..., in: text)) != nil { return true }
        return pathMatches(i, snoopyRegex)
    }
    private static let dcStudios = ["dc entertainment", "dc films", "dc studios", "dc comics"]
    /// 路径里单独的 DC（大写、前后不是字母数字，不会误中 DCP、DCI 等）
    private static let dcPathRegex = try! NSRegularExpression(pattern: "(^|[^A-Za-z0-9])DC([^A-Za-z0-9]|$)", options: [])
    private static func autoDC(_ i: LibraryItem) -> Bool {
        if nets(i).contains(where: { k in dcStudios.contains { k.contains($0) } }) { return true }
        return pathMatches(i, dcPathRegex)
    }
    private static func autoNetflix(_ i: LibraryItem) -> Bool { nets(i).contains { $0.contains("netflix") } }
    private static func autoHBO(_ i: LibraryItem) -> Bool {
        nets(i).contains { $0.contains("hbo") || $0 == "net:max" || $0.contains("home box office") }
    }
    private static let dreamworksRegex = try! NSRegularExpression(pattern: "梦工厂|夢工廠|dreamworks", options: [.caseInsensitive])
    private static func autoDreamWorks(_ i: LibraryItem) -> Bool {
        if nets(i).contains(where: { $0.contains("dreamworks animation") || $0.contains("dreamworks pictures") || $0.contains("dreamworks skg") }) { return true }
        return pathMatches(i, dreamworksRegex)
    }
    private static let ghibliRegex = try! NSRegularExpression(pattern: "吉卜力|ghibli", options: [.caseInsensitive])
    private static func autoGhibli(_ i: LibraryItem) -> Bool {
        if nets(i).contains(where: { $0.contains("studio ghibli") }) { return true }
        return pathMatches(i, ghibliRegex)
    }
    /// 1.23.44 Disney+：Disney+ / Hulu / FX 的剧（公司 Hulu Originals、FX Productions），路径 Disney+ / Disney Plus / Hulu
    private static let disneyPlusRegex = try! NSRegularExpression(pattern: "disney ?\\+|disney ?plus|(^|[^A-Za-z])hulu([^A-Za-z]|$)", options: [.caseInsensitive])
    private static func autoDisneyPlus(_ i: LibraryItem) -> Bool {
        let ns = nets(i)
        if ns.contains(where: { $0 == "net:disney+" || $0.contains("disney plus") || $0.hasPrefix("net:hulu") || $0.contains("hulu originals")
            || $0 == "net:fx" || $0 == "net:fxx" || $0.contains("fx on hulu") || $0.contains("fx productions") || $0.contains("fx networks") }) { return true }
        return pathMatches(i, disneyPlusRegex)
    }
    /// 一部片只归一个品牌：具体 IP（布偶、史努比、漫威、DC）> 频道（尼克、CN）> 片厂（迪斯尼、梦工厂、吉卜力）> 平台（Netflix、HBO）
    static func autoBrand(_ i: LibraryItem) -> Studio? {
        if autoMuppets(i) { return .muppets }
        if autoSnoopy(i) { return .snoopy }
        if autoMarvel(i) { return .marvel }
        if autoDC(i) { return .dc }
        if autoNick(i) { return .nick }
        if autoCN(i) { return .cn }
        // Disney+ 真人剧（曼达洛人等）不算片厂迪斯尼；迪斯尼只留片厂自己的电影 / 动画
        if i.isTV, !isAnimation(i), autoDisneyPlus(i) { return .disneyplus }
        if autoDisney(i) { return .disney }
        if autoDreamWorks(i) { return .dreamworks }
        if autoGhibli(i) { return .ghibli }
        if autoDisneyPlus(i) { return .disneyplus }
        if autoNetflix(i) { return .netflix }
        if autoHBO(i) { return .hbo }
        return nil
    }
    private static let disneyRegex = try! NSRegularExpression(pattern: "迪斯尼|迪士尼|皮克斯|disney|pixar", options: [.caseInsensitive])
    private static func autoDisney(_ i: LibraryItem) -> Bool {
        let ns = nets(i)
        if ns.contains(where: { k in disneyStudios.contains { k.contains($0) } }) { return true }
        for f in i.files.prefix(3) {          // a 「迪士尼」/「Pixar」 folder in the drive path
            let s = f.file.path.contains("/") ? f.file.path : f.file.name
            if disneyRegex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil { return true }
        }
        return false
    }

    private static func collStudioName(_ id: Int?) -> String {
        guard let id else { return "" }
        memoLock.lock(); defer { memoLock.unlock() }
        return collStudio[id]?.rawValue ?? ""
    }

    static func autoCategory(_ i: LibraryItem, ignoreBL: Bool = false) -> Category {
        // Regex-heavy, so memoise per item; the signature changes whenever the inputs do.
        // 1026 编译修复：签名拆显式类型分段拼接，字符串内容与原插值逐字一致
        let sigParts1026: [String] = ["\(ignoreBL)", i.title, i.originalTitle ?? "", String(i.tmdbId ?? 0),
                                      "\(i.kind)", String(i.keywords?.count ?? -1), i.genres?.joined() ?? "",
                                      String(i.files.count), i.files.first?.id ?? "", i.dbGenres?.joined() ?? "-",
                                      String(i.collectionId ?? 0), collStudioName(i.collectionId),
                                      i.files.first?.file.meta["studios"] ?? "", i.files.first?.file.meta["genres"] ?? ""]
        let sig = sigParts1026.joined(separator: "|")
        let key = (ignoreBL ? "b:" : "a:") + i.id
        memoLock.lock(); let hit = autoMemo[key]; memoLock.unlock()
        if let hit, hit.0 == sig { return hit.1 }
        let c = autoCategoryUncached(i, ignoreBL: ignoreBL)
        memoLock.lock(); autoMemo[key] = (sig, c); memoLock.unlock()
        return c
    }
    private static func autoCategoryUncached(_ i: LibraryItem, ignoreBL: Bool) -> Category {
        // BL folders keep their own short dramas; every other 短剧/漫剧/AI 剧 (红果、ReelShort…) lives only in 短剧漫剧
        if !ignoreBL && autoBL(i) { return .bl }
        // 1026 编译修复：复杂集合/布尔表达式拆显式类型中间值
        let shortKw1026: Bool = (i.keywords ?? []).contains(where: { k in
            shortKeywords.contains(k) || (k.hasPrefix("net:") && shortPlatforms.contains { k.contains($0) })
        })
        if matches(i, shortRegex) || shortKw1026 { return .shortDrama }
        if !ignoreBL, let c = collectionCategory(i) { return c }
        if !ignoreBL, let b = autoBrand(i) { return b.category }
        if matches(i, concertRegex) || (i.keywords ?? []).contains(where: { concertKeywords.contains($0) }) { return .concert }
        if i.tmdbId == nil { return .other }
        let anim = isAnimation(i)
        if i.isTV {
            if isVariety(i) { return .variety }
            if anim { return .anime }
            if isDoc(i) { return .doc }
            return .tv
        }
        if anim { return .animeMovie }
        if isDoc(i) { return .doc }
        return .movie
    }
    static func category(_ i: LibraryItem) -> Category {
        if let o = categoryOverride(i.id) { return o }
        // 1.23.56 修：文件夹只设了「类型」没设「归属」时，原来直接返回类型（电影/电视剧…），
        // 把里面布偶、吉卜力等片的品牌也抹掉了，首页 logo 排因此少了布偶。现在先认自动识别出的品牌，类型只决定品牌页里的子栏。
        if let r = FolderRules.rule(i) {
            if let b = r.brand {
                // 1.23.61 修：布偶放在归属「迪斯尼」的文件夹里时被整个算成迪斯尼，logo 排又没了布偶（用户录屏 2026-12-07 10:18）。
                // 文件夹归属是片厂 / 平台 / 频道时，里面自动认出的具体 IP（布偶、史努比、漫威、DC）照样归 IP。
                let a = autoCategory(i)
                if a != b, ipCategories.contains(a), !ipCategories.contains(b) { return a }
                return b
            }
            if let t = r.type {
                if t != .short {
                    let a = autoCategory(i)
                    if Studio.brands.contains(where: { $0.category == a }) { return a }
                }
                return t.category
            }
        }
        return autoCategory(i)
    }
    static func isBL(_ i: LibraryItem) -> Bool { category(i) == .bl }
    /// 具体 IP 品牌：比片厂 / 平台 / 频道更具体，文件夹归属盖不住它们
    private static let ipCategories: Set<Category> = [Studio.muppets.category, Studio.snoopy.category, Studio.marvel.category, Studio.dc.category]

    private static let blKeywords: Set<String> = [
        "boys' love", "boys love", "boy's love", "boys' love (bl)", "bl", "bl drama", "bl series", "bl manga", "bl anime",
        "yaoi", "shounen ai", "shounen-ai", "shōnen-ai", "danmei", "gay romance", "gay love", "gay couple",
        "gay relationship", "gay lead character", "gay theme", "gay kiss", "male homosexuality", "homosexual relationship",
        // 1.23.37：百合和泛 LGBTQ 也归 BL（用户要求）。整词匹配，不做子串，避免误伤
        "girls' love", "girls love", "girl's love", "gl", "gl drama", "gl series", "yuri", "shoujo ai", "shoujo-ai", "shōjo-ai",
        "lesbian", "lesbian relationship", "lesbian romance", "lesbian love", "lesbian couple", "lesbian lead character", "female homosexuality",
        "lgbt", "lgbtq", "lgbtq+", "lgbt interest", "lgbt-interest", "lgbtq interest", "queer", "queer cinema", "queer love", "queer romance",
        "gay", "gay interest", "bisexual", "bisexuality", "transgender", "trans woman", "trans man", "transgender woman",
        "transgender man", "non-binary", "nonbinary", "coming out", "same-sex marriage", "same sex marriage", "same-sex relationship",
        "homosexuality", "homosexual", "lgbt pride", "gay pride", "pride parade",
    ]
    /// Emby / Jellyfin 的 Genres / Tags（小写整词）
    private static let blServerTags: Set<String> = ["lgbt", "lgbtq", "lgbtq+", "gay & lesbian", "gay and lesbian", "queer", "bl", "gl", "boys' love", "girls' love", "yuri", "yaoi", "同性", "耽美", "百合"]
    private static let blRegex = try! NSRegularExpression(pattern: "(^|[^A-Za-z])(BL|GL)([^A-Za-z]|$)|耽美|boys'? ?love|girls'? ?love|yaoi|(^|[^A-Za-z])yuri([^A-Za-z]|$)|(^|[^A-Za-z])lgbtq?\\+?([^A-Za-z]|$)|(^|[^A-Za-z])queer([^A-Za-z]|$)|腐剧|百合剧|百合劇|百合片|百合电影|百合短剧|同性|同志|拉拉|跨性别|跨性別", options: [.caseInsensitive])
    /// 「百合」单独出现时只看文件夹名（整段就是百合，或以百合开头 / 结尾，如「百合」「百合合集」「泰国百合」），不看文件名，避免误伤片名里的百合（如《百合花》）
    private static let lilyFolderRegex = try! NSRegularExpression(pattern: "^(.{0,6}百合|百合.{0,4})$", options: [])
    private static let concertKeywords: Set<String> = ["concert", "concert film", "live concert", "concert tour", "live performance", "music concert"]
    private static let shortKeywords: Set<String> = ["short drama", "vertical drama", "micro drama", "mini drama", "vertical series"]
    /// TMDB networks / production companies of short-drama apps (matched as substrings, lowercased)
    private static let shortPlatforms: [String] = [
        "红果", "hongguo", "reelshort", "dramabox", "shortmax", "goodshort", "flextv", "dramawave", "netshort",
        "reelflix", "moboreels", "topshort", "snackshort", "kalos tv", "minishort", "shorttv", "short tv", "dramareels",
        "河马剧场", "番茄短剧", "点众", "九州短剧", "麦芽短剧", "繁花剧场", "抖音短剧", "快手短剧", "微短剧",
    ]
    private static let concertRegex = try! NSRegularExpression(pattern: "演唱会|演唱會|音乐会|音樂會|巡演|巡回演唱|concert|live tour|world tour|in concert|コンサート|ライブ|콘서트", options: [.caseInsensitive])
    private static let shortRegex = try! NSRegularExpression(pattern: "短剧|短劇|微短剧|竖屏剧|小剧场|漫剧|漫劇|动态漫|動態漫|AI ?短?剧|AI ?短?劇|AIGC ?剧|红果|紅果|hongguo|reel ?short|drama ?box|short ?max|good ?short|net ?short|flex ?tv|drama ?wave|河马剧场|番茄短剧|抖音短剧|快手短剧|九州短剧|麦芽短剧|繁花剧场", options: [.caseInsensitive])
    private static func matches(_ i: LibraryItem, _ re: NSRegularExpression) -> Bool {
        for s in [i.title, i.originalTitle ?? ""] + i.files.prefix(3).map({ $0.file.path.contains("/") ? $0.file.path : $0.file.name }) {
            if re.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil { return true }
        }
        return false
    }
    private static func autoBL(_ i: LibraryItem) -> Bool {
        let kw = i.keywords ?? []
        // 1026 编译修复：长布尔链拆显式类型中间值
        let blKw1026: Bool = kw.contains(where: { k in
            blKeywords.contains(k) || k.contains("boys' love") || k.contains("boys’ love")
                || k.contains("girls' love") || k.contains("girls’ love")
                || k.contains("yaoi") || k.contains("lesbian") || k.contains("lgbt")
        })
        if blKw1026 { return true }
        // 豆瓣「同性」：1.23.37 起百合也算，一律归 BL
        if i.dbGenres?.contains("同性") == true { return true }
        for f in i.files.prefix(3) {
            // Emby / Jellyfin 服务器的类型 / 标签
            if let g = f.file.meta["genres"], g.lowercased().split(separator: "|").contains(where: { blServerTags.contains(String($0).trimmingCharacters(in: .whitespaces)) }) { return true }
            // file / folder names (path-based drives keep folder names in the path)
            let s = f.file.path.contains("/") ? f.file.path : f.file.name
            if blRegex.firstMatch(in: s, range: NSRange(s.startIndex..., in: s)) != nil { return true }
            for comp in s.split(separator: "/").dropLast() {
                let c = String(comp)
                if lilyFolderRegex.firstMatch(in: c, range: NSRange(c.startIndex..., in: c)) != nil { return true }
            }
        }
        return false
    }

    static func genres(_ items: [LibraryItem]) -> [Bucket] {
        var map: [String: [LibraryItem]] = [:]
        for i in items where category(i) != .shortDrama { for g in i.genres ?? [] { map[g, default: []].append(i) } }   // 短剧漫剧 only shows in its own category
        return map.map { Bucket(name: $0.key, items: $0.value) }.sorted { $0.items.count > $1.items.count }
    }


    static func continueWatching(_ items: [LibraryItem]) -> [ContinueEntry] {
        var out: [ContinueEntry] = []
        let r = Resume.snapshot()            // one read of all progress for the whole wall, not 3 lookups per file
        for it in items {
            for f in it.files {
                let ms = r.get(f.id)
                guard ms > 10_000, let at = r.playedAt(f.id) else { continue }
                out.append(ContinueEntry(item: it, file: f, ms: ms, total: r.total(f.id), at: at))
            }
        }
        // one entry per show: the most recent episode
        var seen = Set<String>()
        return out.sorted { $0.at > $1.at }.filter { seen.insert($0.item.id).inserted }
    }

    static func unwatched(_ items: [LibraryItem], marks: ItemMarks) -> [LibraryItem] {
        let r = Resume.snapshot()
        return items.filter { it in
            !marks.watched.contains(it.id) && !it.files.contains { marks.watched.contains($0.id) || r.get($0.id) > 10_000 }
        }
    }
}

// MARK: - Home

/// Everything the home screen shows, computed once per library change (not on every render).
struct HomeShelves {
    var recent: [LibraryItem] = []
    var movies: [LibraryItem] = []
    var shows: [LibraryItem] = []
    var animeMovies: [LibraryItem] = []
    var anime: [LibraryItem] = []
    var bl: [LibraryItem] = []
    /// 1.23.41 品牌入口：每个品牌的条目（最近添加在前）
    var brands: [Groupings.Studio: [LibraryItem]] = [:]
    var shortDramas: [LibraryItem] = []
    var concerts: [LibraryItem] = []
    var docs: [LibraryItem] = []
    var variety: [LibraryItem] = []
    var other: [LibraryItem] = []
    var unwatched: [LibraryItem] = []
    var genres: [Bucket] = []
    var hero: [LibraryItem] = []
    var cont: [ContinueEntry] = []
    var nMovies = 0, nShows = 0, nOther = 0

    @MainActor static func build(_ items: [LibraryItem], marks: ItemMarks) -> HomeShelves {
        var h = HomeShelves()
        let recent = items.sorted { $0.added > $1.added }
        h.recent = recent
        var by: [Groupings.Category: [LibraryItem]] = [:]
        for it in recent { by[Groupings.category(it), default: []].append(it) }
        h.movies = by[.movie] ?? []
        h.animeMovies = by[.animeMovie] ?? []
        h.shows = by[.tv] ?? []
        h.anime = by[.anime] ?? []
        h.variety = by[.variety] ?? []
        h.docs = by[.doc] ?? []
        h.bl = by[.bl] ?? []
        for b in Groupings.Studio.brands { if let xs = by[b.category], !xs.isEmpty { h.brands[b] = xs } }
        h.shortDramas = by[.shortDrama] ?? []
        h.concerts = by[.concert] ?? []
        h.other = by[.other] ?? []
        h.unwatched = Groupings.unwatched(recent, marks: marks)
        h.genres = Groupings.genres(items)
        let withArt = recent.filter { hasArt1031($0) }
        h.hero = Array(LaunchShuffle.shuffled(withArt.isEmpty ? recent : withArt, salt: 1).prefix(8))
        h.cont = Groupings.continueWatching(items)
        // same rule as 设置 › 资源库: matched films / matched series / not matched online (BL, 纪录片… count as 电影 or 电视剧 by type)
        for it in items {
            // unmatched ones the user moved into a category count by type, not as 其他
            if it.tmdbId == nil, Groupings.category(it) == .other { h.nOther += 1 } else if it.isTV { h.nShows += 1 } else { h.nMovies += 1 }
        }
        return h
    }
}

/// Scan counters live in their own object so ticking numbers don't re-render the whole home screen.
@MainActor
final class ScanLive: ObservableObject {
    @Published var line: String?
    @Published var progress = ""
}

struct ScanCountLine: View {
    @ObservedObject var live: ScanLive
    var body: some View {
        if let line = live.line {
            Text(line).font(.footnote).foregroundStyle(.white.opacity(0.75)).monospacedDigit().multilineTextAlignment(.center)
        }
    }
}

struct HomeView: View {
    @EnvironmentObject var library: LibraryStore
    @EnvironmentObject var settings: AppSettings
    @EnvironmentObject var sources: SourceStore
    @EnvironmentObject var router: PlaybackRouter
    @ObservedObject private var marks = ItemMarks.shared
    @State private var showFolders = false
    @State private var showReading790 = false   // 790 阅读频道（电子书/漫画共用入口，顶部胶囊切换）
    @AppStorage("reading.mode790") private var readingMode790 = ReadingMode790.ebook.rawValue
    @State private var showPending = false
    @State private var resumeTick = 0
    @State private var contDirty = false
    @State private var path = NavigationPath()
    @State private var shelves = HomeShelves()
    @State private var barVisible = true
    @State private var playNote933: String?   // 933 继续观看来源已删等点播失败提示

    @State private var lastBuild = Date.distantPast
    @State private var lastContinueCheck850 = Date.distantPast   // C路850 继续观看空时防全库重扫
    /// While 数据同步中 the items change every few seconds; rebuilding every shelf that often recreated the
    /// tiles under the finger and cancelled taps (nothing opened). During a scan rebuild at most every 15 s.
    private func refreshContinue() {
        lastContinueCheck850 = Date()
        var t = Transaction(); t.disablesAnimations = true
        withTransaction(t) { shelves.cont = Groupings.continueWatching(library.items) }
    }

    private func rebuild(force: Bool = false, gate: Bool = true) {
        // Long-press menu open (or just closing): swapping the shelves under it made the lift/dismiss stutter.
        if gate, MenuGate.busy { MenuGate.pending = true; return }
        if !force, library.scanning || library.dirScan != nil || library.enrichLeft > 0, Date().timeIntervalSince(lastBuild) < 15 { return }
        // 1.23.68：在后台时不重排（以前退到后台还在主线程跑分类正则，系统等 5 秒杀进程）
        if UIApplication.shared.applicationState == .background { bgDirty = true; return }
        lastBuild = Date()
        // 分类要跑很多正则：先在后台线程把每部片的分类算好（有缓存），主线程只做分组，不卡界面
        let items = library.items
        buildGen += 1
        let gen = buildGen
        Task.detached(priority: .userInitiated) {
            for i in items { _ = Groupings.autoCategory(i) }
            Groupings.saveMemo()
            await MainActor.run {
                guard gen == buildGen else { return }
                if MenuGate.busy { MenuGate.pending = true; return }    // 算完时长按菜单开着：等菜单关了再换
                var t = Transaction(); t.disablesAnimations = true
                withTransaction(t) { shelves = HomeShelves.build(library.items, marks: marks) }
            }
        }
    }
    @State private var buildGen = 0
    @State private var bgDirty = false
    @State private var heroSync = HeroSync()
    @Environment(\.splashActive796) private var splashActive796   // 796 开屏期轮播暂停
    @State private var scrollTopInset: CGFloat? = nil   // 1.23.254 海报顶边贴屏幕顶
    @Namespace private var detailNS      // 1.23.252 海报 ↔ 详情页 zoom 转场

    // 1025 编译修复：预取 id/URL 拆显式类型，body 链不再内联复杂表达式
    private var prefetchID1025: String {
        let heroIDs: [String] = shelves.hero.map(\.id)
        let recentIDs: [String] = shelves.recent.prefix(30).map(\.id)
        return heroIDs.joined() + "|" + recentIDs.joined()
    }
    private var prefetchURLs1025: [URL] {
        var urls: [URL] = []
        let heroURLs: [URL] = shelves.hero.compactMap { heroFirstArt1032($0) }
        urls += heroURLs
        let contURLs: [URL] = shelves.cont.compactMap { entry in
            entry.file.still ?? homeCardURL1036(entry.item)
        }
        urls += contURLs
        let recentURLs: [URL] = shelves.recent.prefix(30).compactMap { wideURL1040($0) }   // 1044 手机/iPad 预取横图与最近更新显示一致
        urls += recentURLs
        let rows: [[LibraryItem]] = [shelves.movies, shelves.animeMovies, shelves.shows, shelves.anime,
                                     shelves.variety, shelves.docs, shelves.concerts, shelves.bl, shelves.other]
        for row in rows {
            let rowURLs: [URL] = row.prefix(12).compactMap { homeCardURL1036($0) }
            urls += rowURLs
        }
        for bucket in shelves.genres.prefix(12) {
            // 1040 预取与 GenreCard 实际 artItems 一致（只认有竖图的条目前三张），原取未过滤前三张对不上
            let bucketURLs: [URL] = bucket.items.filter { $0.poster != nil }.prefix(3).compactMap { homeCardURL1036($0) }
            urls += bucketURLs
        }
        return urls
    }

    // 1026 编译修复：主页 body 拆命名子视图/显式类型中间值，只修编译不改布局颜色功能字号
    private func groupCollections1026(_ t: String) -> Bool {
        let named1026: Bool = t == "电影" || t == "动画电影"
        let suffixed1026: Bool = t.hasSuffix(" · 电影") || t.hasSuffix(" · 动画电影")
        return MetaPrefs.movieSeries && (named1026 || suffixed1026)
    }

    @ViewBuilder private func shelfDestination1026(_ r: ShelfRoute) -> some View {
                switch r {
                case .items(let t, let ids): ItemGridView(title: t, ids: ids, groupCollections: groupCollections1026(t))
                case .collection(let t, let ids): ItemGridView(title: t, ids: ids, sortByYear: true)
                case .buckets(let t, let b): BucketListView(title: t, buckets: b)
                case .bl: ItemGridView(title: "BL", ids: [], bl: true)
                case .marvel: ItemGridView(title: "漫威", ids: [], disney: true, studio: .marvel)
                case .disney: ItemGridView(title: "迪斯尼", ids: [], disney: true)
                case .nick: ItemGridView(title: "尼克频道", ids: [], disney: true, studio: .nick)
                case .cn: ItemGridView(title: "CN卡通", ids: [], disney: true, studio: .cn)
                case .short: BrandPageView(studio: .short)     // 1.23.172 和迪斯尼一样：大海报 + 分类行 + 顶部 logo
                case .music: MusicHomeView()
                case .brand(let b): BrandPageView(studio: b)
                }
    }

    @ViewBuilder private func readingDestination1026(_ r: ReadingRoute) -> some View {
                switch r {
                case .home: ReadingChannel790(initial: .ebook)   // 790 阅读频道电子书态（功能数据与漫画分开）
                case .comic: ReadingChannel790(initial: .comic)  // 790 阅读频道漫画态
                }
    }

    @ViewBuilder private var homeRows1026: some View {
                            HeroCarousel(items: shelves.hero, sync: heroSync, topInset: scrollTopInset, paused796: splashActive796, padHero1038: true)
                            // 925 空库扫描中 hero 无高度：内容原顶到状态栏下与三卡/胶囊/圆钮叠压。
                            // 无 hero 时先留安全区+顶栏高，扫描面板占位，统计卡正常排在下方。
                            if shelves.hero.isEmpty {
                                Color.clear.frame(height: safeTop925 + 32)   // +栈距26 = 顶栏下留14
                                if library.scanning { scanningEmpty925 }   // 926 扫到第一批 items 非空但 hero 未建时面板原消失整页空白，hero 到才撤
                            }
                            banners
                            continueRow
                            wideRow("最近更新", shelves.recent)
                            brandRow
                            shelfRow("电影", shelves.movies)
                            shelfRow("动画电影", shelves.animeMovies)
                            shelfRow("电视剧", shelves.shows)
                            // 1.23.51：首页顶部品牌行已有「短剧」入口，这一排去掉（用户 2026-12-07）
                            shelfRow("动画", shelves.anime)
                            shelfRow("综艺", shelves.variety)
                            shelfRow("纪录片", shelves.docs)
                            shelfRow("演唱会", shelves.concerts)
                            shelfRow("BL", shelves.bl, route: .bl)
                            shelfRow("其他", shelves.other)
                            bucketRow("类型", shelves.genres)
                            stats
    }

    private var homeScroll1026: some View {
                    ScrollView {
                        LazyVStack(alignment: .leading, spacing: 26) {
                            homeRows1026
                        }
                        .padding(.bottom, 120)
                    }
                    .scrollIndicators(.hidden)
                    .ignoresSafeArea(edges: .top)
                    .onScrollGeometryChange(for: CGFloat.self) { $0.contentInsets.top } action: { _, v in
                        if scrollTopInset != v { scrollTopInset = v }
                    }
                    .refreshable { await library.scanNewOnly() }     // pull = 只扫新增（1.23.65 含 115，限速串行）
                    // hide the top controls while scrolling down, bring them back on any upward scroll (or at the top)
                    .onScrollGeometryChange(for: CGFloat.self) { g in g.contentOffset.y + g.contentInsets.top } action: { old, y in
                        let show: Bool
                        if y < 40 { show = true }
                        else if y - old > 6 { show = false }
                        else if old - y > 6 { show = true }
                        else { return }
                        if show != barVisible { withAnimation(.easeInOut(duration: 0.2)) { barVisible = show } }
                    }
    }

    @ViewBuilder private var homeContent1026: some View {
        if !library.loaded && !library.preview {
            HomeSkeleton()
        } else if library.items.isEmpty && !library.scanning {
            emptyState.padding(.top, 140)
        } else {
            homeScroll1026
        }
    }

    private var homeRoot1026: some View {
        ZStack(alignment: .top) {
            VideoBackdrop()
            if !shelves.hero.isEmpty { HeroBlurBackdrop(sync: heroSync) }   // 1.23.252 独立背景层
            homeContent1026
            topBar
                .opacity(barVisible ? 1 : 0)
                .offset(y: barVisible ? 0 : -24)
                .allowsHitTesting(barVisible)
        }
            .toolbar(.hidden, for: .navigationBar)
            .navigationDestination(for: LibraryItem.self) { DetailView(itemId: $0.id) }
            .detailRouteDestination()
            .navigationDestination(for: ShelfRoute.self) { r in shelfDestination1026(r) }
            .navigationDestination(for: ReadingRoute.self) { r in readingDestination1026(r) }
            .onReceive(NotificationCenter.default.publisher(for: .readingOpenMusic)) { _ in
                ReadingNav.fromReading = false
                if !path.isEmpty { path.removeLast() }
                path.append(ShelfRoute.music)
            }
            .sheet(isPresented: $showFolders) { LibraryFoldersView().sheetSize623(.fixed) } // 608 无档位短列表补三分之一可上拉
            .fullScreenCover(isPresented: $showReading790) {
                ReadingChannel790(initial: ReadingMode790(rawValue: readingMode790) ?? .ebook)
            }
            .sheet(isPresented: $showPending) { PendingMatchView().environmentObject(library).sheetSize623(.fixed) } // 608 无档位短列表补三分之一可上拉
            // progress only feeds the 继续观看 row: refresh that row alone, and not at all while the player is up
    }

    var body: some View {
        NavigationStack(path: $path) {
            homeRoot1026
            .onReceive(NotificationCenter.default.publisher(for: .resumeChanged).throttle(for: .seconds(3), scheduler: RunLoop.main, latest: true)) { _ in
                resumeTick += 1
                if router.request != nil { contDirty = true } else { refreshContinue() }
            }
            .onChange(of: router.request == nil) { _, closed in
                if closed, contDirty { contDirty = false; refreshContinue() }
            }
            .onReceive(library.$items.debounce(for: .seconds(1.5), scheduler: RunLoop.main)) { _ in rebuild() }
            .onReceive(NotificationCenter.default.publisher(for: .categoryChanged)) { _ in
                MenuGate.pending = true; MenuGate.flushSoon()
            }
            // 1.23.180 用户手动移动分类走单独通道：不经 MenuGate，等面板收起后直接重建首页
            .onReceive(NotificationCenter.default.publisher(for: .userMoved)) { _ in
                DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { MenuGate.pending = false; rebuild(force: true, gate: false) }
            }
            .onReceive(NotificationCenter.default.publisher(for: .menuGateFlush)) { _ in
                if MenuGate.pending, !MenuGate.busy { MenuGate.pending = false; rebuild(force: true) }
            }
            .onReceive(marks.objectWillChange.debounce(for: .seconds(0.3), scheduler: RunLoop.main)) { _ in rebuild() }
            .onAppear {
                // 1.23.185 从阅读页返回：阅读走单独的通道，不重排首页
                if ReadingNav.fromReading { ReadingNav.fromReading = false; return }
                // 850 切回媒体库不再每次全库重排（6358 部排序分组）；数据变化有各自触发，
                // 这里只在从未建过或距上次 >120 秒时重排，其余只刷新继续观看。
                // C路850：原判 shelves.recent.isEmpty，库为空/最近更新为空时每次切回都全库重排；
                // 改判 lastBuild 是否建过。继续观看为空且刚查过也不再全库扫进度。
                if lastBuild == .distantPast || Date().timeIntervalSince(lastBuild) > 120 {
                    rebuild(force: true)
                } else if !shelves.cont.isEmpty || Date().timeIntervalSince(lastContinueCheck850) > 60 {
                    refreshContinue()
                }
            }
            .onReceive(NotificationCenter.default.publisher(for: UIApplication.didBecomeActiveNotification)) { _ in
                if bgDirty { bgDirty = false; rebuild(force: true) }
            }
            .onChange(of: library.loaded) { _, v in if v { rebuild(force: true) } }
            .onChange(of: library.preview) { _, v in if v { rebuild(force: true) } }
            .onChange(of: library.scanning) { _, v in if !v { rebuild(force: true) } }
            .onChange(of: library.enrichLeft == 0) { _, v in if v { rebuild(force: true) } }
            .task { await library.enrich() }
            // 1023 M17 书架滚动预取：hero/继续观看/最近更新/各书架前排/类型卡的图
            // 一次合并提前解码进内存（prefetch 单代际，逐行调用会互相取消），
            // 滚动到时不闪占位；只读盘不发网络，缺图仍由卡片自己加载。
            .task(id: prefetchID1025) {
                let urls: [URL] = prefetchURLs1025
                if !urls.isEmpty { PosterCache.shared.prefetch(urls) }
            }
        }
        .environment(\.detailZoomNS, detailNS)
        .modifier(MusicStackRoot(id: "home", path: $path))      // 1.23.252 补 音乐播放页「前往专辑 / 艺术家」推到这个栈（只在有音乐页显示时）
        .dynamicTypeSize(.large)   // 942 影视主页/继续观看/分类品牌详情推入页字号锁定，不跟系统文字大小变
    }


    // MARK: top bar

    /// 1002 iPad 影视主页顶栏菜单衬底闸门（用户截图：右上
    /// 音乐/阅读/三点清玻璃圆钮压海报行看不清）。垫黑 58% 实底。
    /// 1017 M9 不再绑 regular：iPad 分屏窄窗（compact）同样压海报，
    /// 一并垫底；手机（含横屏）原样清玻璃不动。
    private var padMenu1002: Bool { Device.isPad }

    // 1026 编译修复：顶栏拆命名子视图 + 扫描文案显式类型
    private var topScanning1026: Bool { library.scanning || library.dirScan != nil || library.enrichLeft > 0 }
    private var scanText1026: String {
        if library.scanning { return library.scanQueued933 ? "影视同步中 · 已排队再扫" : "影视同步中" }
        return library.dirScan ?? "补全分类 剩余 \(library.enrichLeft)"
    }

    private var scanCapsule1026: some View {
                HStack(spacing: 8) {
                    Image(systemName: "play.fill").foregroundStyle(.green)
                    Text(scanText1026).font(.subheadline.weight(.medium)).monospacedDigit().lineLimit(1).minimumScaleFactor(0.8)   // 924 只报影视自己的同步；925 长文案截断不挤圆钮
                    ProgressView().controlSize(.small).tint(.green)
                }
                .padding(.horizontal, 16).frame(height: 44)
                .glass(in: Capsule())
                .background { if padMenu1002 { Capsule().fill(Color.black.opacity(0.58)) } }   // 1002 同三钮衬底
                .transition(.opacity)
    }

    private var musicButton1026: some View {
            Button { path.append(ShelfRoute.music) } label: {
                Image(systemName: "music.note").font(.headline).frame(width: 44, height: 44)
            }
            .glass(in: Circle(), interactive: true)
            .background { if padMenu1002 { Circle().fill(Color.black.opacity(0.58)) } }   // 1002 压海报看得清
            .accessibilityLabel("音乐")
    }

    private var readingButton1026: some View {
            // 790 阅读频道：电子书/漫画共用一个入口全屏打开，里面顶部胶囊切换，
            // 两边功能/数据/搜索/收藏/阅读器全分开不合并；打开回到上次看的那一态。
            Button { ReadingNav.fromReading = true; showReading790 = true } label: {
                Image(systemName: "book").font(.headline).frame(width: 44, height: 44)
            }
            .glass(in: Circle(), interactive: true)
            .background { if padMenu1002 { Circle().fill(Color.black.opacity(0.58)) } }   // 1002 压海报看得清
            .accessibilityLabel("阅读")
    }

    private var moreMenu1026: some View {
            LockedMenu {
                // 1.23.50 整理：扫描 → 整理
                Section {
                    Button { Task { await library.scanNewOnly() } } label: { Label(library.scanning ? "只扫新增文件（扫完排队执行）" : "只扫新增文件", systemImage: "plus.magnifyingglass") }
                    Button { Task { await library.scanFullExcept115() } } label: { Label(library.scanning ? "全盘重新扫描（扫完排队执行）" : "全盘重新扫描（不含 115）", systemImage: "arrow.clockwise") }
                }
                Section {
                    if library.pendingCount > 0 {
                        Button { showPending = true } label: { Label("待确认匹配（\(library.pendingCount)）", systemImage: "questionmark.circle") }
                    }
                    Button { showFolders = true } label: { Label("管理媒体库文件夹", systemImage: "folder.badge.gearshape") }
                }
            } label: {
                Image(systemName: "ellipsis").font(.headline).frame(width: 44, height: 44)
            }
            .glass(in: Circle(), interactive: true)
            .background { if padMenu1002 { Circle().fill(Color.black.opacity(0.58)) } }   // 1002 压海报看得清
            .accessibilityLabel("更多")
    }

    private var topBar: some View {
        HStack {
            if topScanning1026 { scanCapsule1026 }
            Spacer()
            musicButton1026
            readingButton1026
            moreMenu1026
        }
        .foregroundStyle(.white)
        .padding(.horizontal, 16)
        .animation(.easeInOut, value: library.scanning)
    }
    /// 925 影视主页顶部安全区（与 HeroCarousel.safeTop 同口径）
    private var safeTop925: CGFloat {
        (UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.keyWindow?.safeAreaInsets.top) ?? 0
    }

    /// 925 空库扫描中占位面板：进度固定位置显示，不悬在空底上
    private var scanningEmpty925: some View {
        VStack(spacing: 12) {
            ProgressView().controlSize(.large).tint(.white)
            Text("正在扫描影视库").font(.title3.bold()).foregroundStyle(.white)
            ScanCountLine(live: library.live)
            Text("扫到的影片会显示在这里").font(.subheadline).foregroundStyle(.white.opacity(0.6))
        }
        .frame(maxWidth: .infinity)
        .padding(.vertical, 36).padding(.horizontal, 24)
        .background(HomeStyle.card, in: RoundedRectangle(cornerRadius: 24, style: .continuous))
        .padding(.horizontal, 16)
    }

    // 1026 编译修复：横幅显隐条件拆显式类型中间值
    private var resultBanner1026: String? {
        guard let r = library.lastResult, !library.scanning, library.dirScan == nil else { return nil }
        let hit1026: Bool = r.hasPrefix("扫描失败") || r.contains("读取失败")
            || r.contains("没在") || r.hasPrefix("「")
        return hit1026 ? r : nil
    }

    @ViewBuilder private var banners: some View {
        if let playNote933 {
            Label(playNote933, systemImage: "exclamationmark.triangle").font(.footnote).padding(12)
                .background(HomeStyle.card, in: RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal, 16)
                .onTapGesture { self.playNote933 = nil }
        }
        // 933 部分失败（扫描完成但有文件夹读失败）也显横幅，原只认失败/没找到前缀被吞
        if let r = resultBanner1026 {
            Label(r, systemImage: r.hasPrefix("「") ? "checkmark.circle" : "exclamationmark.triangle").font(.footnote).padding(12)
                .background(HomeStyle.card, in: RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal, 16)
                .onTapGesture { library.lastResult = nil }
        }
        if settings.tmdbKey.isEmpty {
            Label("在设置里填写 TMDB API Key，即可自动获取海报、类型和评分", systemImage: "info.circle")
                .font(.footnote).padding(12)
                .background(HomeStyle.card, in: RoundedRectangle(cornerRadius: 14))
                .padding(.horizontal, 16)
        }
    }

    // MARK: rows

    private static let shelfLogos: [String: (String, CGFloat)] = ["漫威": ("logo-marvel", 26), "迪斯尼": ("logo-disney", 30), "尼克频道": ("logo-nick", 22), "CN卡通": ("logo-cn", 34)]
    private func header(_ title: String, count: Int, route: ShelfRoute) -> some View {
        HStack {
            // 迪斯尼 / 尼克频道 / CN卡通: the studio's logo instead of the name (user, 2026-11-29)
            if let logo = Self.shelfLogos[title] {
                Image(logo.0).resizable().scaledToFit().frame(height: logo.1)
                    .accessibilityLabel(title)
            } else {
                Text(title).font(.title3.bold())
            }
            Spacer()
            // Button + path.append: a NavigationLink whose value (thousands of ids) changes on every
            // rebuild during sync/enrich lost the tap.
            Button { path.append(route) } label: {
                HStack(spacing: 3) { Text("全部 · \(count)"); Image(systemName: "chevron.right") }
                    .font(.subheadline).foregroundStyle(.white.opacity(0.75))
                    .contentShape(Rectangle())
            }
            .buttonStyle(.plain).hit44(12)   // 663 全部·N约20高扩命中44
        }
        .padding(.horizontal, 16)
    }

    @ViewBuilder private var continueRow: some View {
        let list = shelves.cont
        if !list.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                header("继续观看", count: list.count, route: .items("继续观看", list.map { $0.item.id }))
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(list) { e in
                            Button { play(e.file, e.item) } label: { ContinueCard(entry: e, home1036: true) }
                                .buttonStyle(.plain)
                                .lockedContextMenu {
                                    Section { Button { Resume.clear(e.file.id); ItemMarks.shared.watched.remove(e.file.id); play(e.file, e.item) } label: { Label("从头播放", systemImage: "arrow.counterclockwise") } }
                                    Button("从继续观看中移除", role: .destructive) { Resume.clear(e.file.id); ItemMarks.shared.watched.remove(e.file.id) }
                                }
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    @ViewBuilder private func shelfRow(_ title: String, _ items: [LibraryItem], route: ShelfRoute? = nil) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                header(title, count: items.count, route: route ?? .items(title, items.map(\.id)))
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 12) {
                        ForEach(items.prefix(30)) { it in
                            NavigationLink(value: DetailRoute(it, "shelf|" + title)) { PosterTile(item: it, width: Device.isPad ? 112 : 104, zoomID: DetailRoute(it, "shelf|" + title).src, home1036: true) }.buttonStyle(.plain).categoryMenu(it)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    /// 1.23.41 品牌入口：一排可横滑的 logo，没内容的品牌不显示
    @ViewBuilder private var brandRow: some View {
        let list = Groupings.Studio.brands.filter { shelves.brands[$0] != nil }
        if !list.isEmpty || !shelves.shortDramas.isEmpty {
            ScrollView(.horizontal, showsIndicators: false) {
                LazyHStack(spacing: 12) {
                    // 1.23.45：最前面的「短剧」入口 → 现有「短剧漫剧」分类页
                    if !shelves.shortDramas.isEmpty {
                        Button { path.append(ShelfRoute.short) } label: { ShortDramaLogoCard() }
                            .buttonStyle(.plain)
                            .accessibilityLabel("短剧")
                    }
                    ForEach(list, id: \.self) { b in
                        Button { path.append(ShelfRoute.brand(b)) } label: { BrandLogoCard(studio: b) }
                            .buttonStyle(.plain)
                            .accessibilityLabel(b.name)
                    }
                }
                .padding(.horizontal, 16)
            }
        }
    }

    /// 1.23.40「最近更新」：横版剧照卡片，下面片名和「年份 · 类型」（按用户参考图）
    @ViewBuilder private func wideRow(_ title: String, _ items: [LibraryItem]) -> some View {
        if !items.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                header(title, count: items.count, route: .items(title, items.map(\.id)))
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(alignment: .top, spacing: 14) {
                        ForEach(items.prefix(30)) { it in
                            // 1.23.206：点「最近更新」进不了详情页 → 直接压入导航栈，整张卡可点
                            Button { path.append(DetailRoute(it, "wide|" + title)) } label: { WideTile(item: it, zoomID: DetailRoute(it, "wide|" + title).src, home1036: true).contentShape(Rectangle()) }.buttonStyle(.plain).categoryMenu(it)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    @ViewBuilder private func bucketRow(_ title: String, _ buckets: [Bucket]) -> some View {
        if !buckets.isEmpty {
            VStack(alignment: .leading, spacing: 10) {
                header(title, count: buckets.count, route: .buckets(title, buckets))
                ScrollView(.horizontal, showsIndicators: false) {
                    LazyHStack(spacing: 12) {
                        ForEach(buckets) { b in
                            NavigationLink(value: ShelfRoute.items(b.name, b.items.map(\.id))) {
                                GenreCard(bucket: b, home1036: true).frame(width: 198)
                            }
                            .buttonStyle(.plain)
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
    }

    // 1026 编译修复：统计区拆命名子视图 + 集合表达式显式类型
    private var fileCount1026: Int { library.items.reduce(0) { $0 + $1.files.count } }
    private var perSource1026: [(String, Int, Int)] {
                guard !library.scanning else { return [] }
                var d: [UUID: (Set<String>, Int)] = [:]
                for it in library.items { for f in it.files { d[f.sourceId, default: ([], 0)].0.insert(it.id); d[f.sourceId, default: ([], 0)].1 += 1 } }
                return d.compactMap { k, v in SourceStore.shared.source(k).map { ($0.name, v.0.count, v.1) } }.sorted { $0.2 > $1.2 }
    }

    private func statsCards1026(movies: Int, shows: Int, other: Int) -> some View {
            HStack(spacing: 10) {
                LibraryStatCard(title: "电影", count: movies)
                LibraryStatCard(title: "电视剧", count: shows)
                LibraryStatCard(title: "其他", count: other)
            }
            .padding(.horizontal, 16)
    }

    private var rescanButton1026: some View {
            Button { Task { await library.scan(manual: true) } } label: {
                HStack(spacing: 8) {
                    if library.scanning { ProgressView().controlSize(.small) } else { Image(systemName: "arrow.clockwise") }
                    Text(library.scanning ? "正在扫描…" : "重新扫描文件")
                }
                .font(.subheadline).padding(.horizontal, 22).frame(height: 40)
                .background(HomeStyle.card, in: Capsule())
            }
            .buttonStyle(.plain).hit44(2)   // 663 重新扫描胶囊40扩命中44
            .disabled(library.scanning)
    }

    private var stats: some View {
        let movies = shelves.nMovies, shows = shelves.nShows, other = shelves.nOther
        return VStack(spacing: 14) {
            statsCards1026(movies: movies, shows: shows, other: other)
            Text("共 \(library.items.count) 部影片 · \(fileCount1026) 个视频文件")
                .font(.footnote).foregroundStyle(.white.opacity(0.6)).monospacedDigit()
            // 1.23.102：按网盘分开显示
            let per: [(String, Int, Int)] = perSource1026
            if per.count > 1 || library.folders.contains(where: { $0.dir.meta["root"] == "1" }) {
                ForEach(per, id: \.0) { p in
                    Text("\(p.0)：\(p.1) 部 · \(p.2) 个文件").font(.caption).foregroundStyle(.white.opacity(0.5)).monospacedDigit()
                }
            }
            if let d = library.lastScan {
                Text("上次更新时间：\(d.formatted(.dateTime.year().month().day().hour().minute()))")
                    .font(.footnote).foregroundStyle(.white.opacity(0.6))
            }
            // 925 空库扫描中进度已在顶部面板显示，这里不重复
            if !(library.scanning && shelves.hero.isEmpty) { ScanCountLine(live: library.live) }   // 926 与面板同条件不重复
            rescanButton1026
        }
        .frame(maxWidth: .infinity)
        .padding(.top, 6)
    }
    private var emptyState: some View {
        VStack(spacing: 14) {
            Image(systemName: "film.stack").font(.system(size: 52)).foregroundStyle(.pink)
            Text("媒体库还是空的").font(.title3.bold())
            Text("到「文件源」或「服务器」里添加 SMB、WebDAV、Emby、Jellyfin 或网盘，长按任意文件夹或视频选择「添加到媒体库」，即可生成海报墙。")
                .font(.subheadline).foregroundStyle(.secondary).multilineTextAlignment(.center)
        }
        .padding(28)
        .glass(in: RoundedRectangle(cornerRadius: 28, style: .continuous))
        .padding()
    }

    private func play(_ f: LibraryFile, _ item: LibraryItem) {
        // 933 继续观看来源已删不再静默无反应
        guard let src = sources.source(f.sourceId) else {
            playNote933 = "「\(item.title)」的文件源已删除，放不了；长按可从继续观看中移除"
            return
        }
        let t = item.isTV ? "\(item.title) 第\(f.episode ?? 0)集" : item.title
        router.play(PlayRequest(source: src, file: f.file, siblings: [], title: t, extraSubtitles: f.subtitles, itemId: item.id, fileId: f.id))
    }
}

// MARK: - Hero carousel


/// 1038 iPad 顶部大海报竖图链（用户定版 2026-12-31，只此处用，
/// 不影响 1031 通道规则与 1036 首页卡片竖海报）。
func heroPosterChain1036(poster: URL?, posterHi: URL?) -> [URL?] {
    // 1042 异图 posterHi 不再进竖链顶替本地/原海报（details 到位换链闪图/换脸）；
    // 只有同图高清版或 poster 缺失时才用 posterHi。
    let hiFirst = posterHi != nil && (poster == nil || sameArt1023(posterHi, poster))
    let primary1042 = hiFirst ? posterHi : poster
    return dedup1031([primary1042, hiFirst ? poster : nil,
                      tmdbSize1023(primary1042, "w780"), tmdbSize1023(primary1042, "w342")])
}
/// 1042 iPad 大海报横图整链：backdrop/detailsBackdrop 全档，不再只轮到前两张。
func heroBackdropChain1042(backdrop: URL?, detailsBackdrop: URL?) -> [URL?] {
    dedup1031([backdrop, detailsBackdrop, tmdbSize1023(backdrop, "w780"),
               tmdbSize1023(detailsBackdrop, "w780")])
}
/// 1042 iPad 大海报统一闸门/高度：首页/品牌/骨架/详情共用同一口径，
/// 按实际内容宽判定（分屏窄窗 <600 走旧口径），不再各算各的。
func padHeroActive1042(width: CGFloat) -> Bool { Device.isPad && width >= 600 }
func padHeroHeight1042(width: CGFloat, portrait: Bool) -> CGFloat {
    portrait ? width * 4 / 3 : width * 9 / 16
}

/// 1038 界面方向（旋转时更新，分屏变窄不变）：方向取界面方向，
/// 不看窗口宽高。effectiveGeometry 为 iOS 26 API、部署目标 18，
/// 用等价的 scene.interfaceOrientation。
@MainActor
final class PadOrientation1036: ObservableObject {
    static let shared = PadOrientation1036()
    @Published private(set) var portrait = true
    private init() {
        refresh()
        // 1041 设备方向通知在界面真正转完前就发，此时 interfaceOrientation
        // 还是旧方向，单读一次横屏永远停在竖屏（用户1040包实证）。通知后
        // 延时重读两轮 + 回前台重读，PadHero 几何变化时也重读（见下）。
        for name in [UIDevice.orientationDidChangeNotification,
                     UIScene.didActivateNotification] {
            NotificationCenter.default.addObserver(forName: name,
                                                   object: nil, queue: .main) { _ in
                MainActor.assumeIsolated {
                    PadOrientation1036.shared.refresh()
                    Task { @MainActor in
                        for wait1041 in [350, 800] as [UInt64] {
                            try? await Task.sleep(nanoseconds: wait1041 * 1_000_000)
                            PadOrientation1036.shared.refresh()
                        }
                    }
                }
            }
        }
    }
    func refresh() {
        // 1041 冷启动横屏时场景可能还没 foregroundActive，原只认该状态
        // 读不到就停在初值竖屏。放宽到带 keyWindow 的窗口场景。
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        // 1042 多窗口：优先真正 key 的窗口所在场景，免得读到别的窗口方向。
        let scene = scenes.first { $0.activationState == .foregroundActive && $0.windows.contains { $0.isKeyWindow } }
            ?? scenes.first { $0.activationState == .foregroundActive && $0.keyWindow != nil }
            ?? scenes.first { $0.activationState == .foregroundActive }
            ?? scenes.first { $0.windows.contains { $0.isKeyWindow } }
            ?? scenes.first { $0.keyWindow != nil } ?? scenes.first
        guard let scene else { return }
        let o = scene.interfaceOrientation
        // 界面方向未知（冷启动早期）时用场景坐标空间宽高兜底，不看窗口
        // 宽高，分屏变窄不切通道口径不变。
        let p = o == .unknown ? scene.coordinateSpace.bounds.width < scene.coordinateSpace.bounds.height
                              : o.isPortrait
        if p != portrait { portrait = p }
    }
}

/// 1038 iPad 顶部大海报（用户定版，替代 1037 全横图）：竖屏竖海报
/// posterHi/poster，高 = 宽 × 4/3，顶对齐只裁底部约 11%；横屏横图
/// backdrop/detailsBackdrop，高 = 宽 × 9/16 整张不裁。底部渐隐到
/// 页面底色，文字/按钮压渐隐区，下一区块紧接其后。
struct PadHero1036<Overlay: View>: View {
    var poster: URL?
    var posterHi: URL?
    var backdrop: URL?
    var detailsBackdrop: URL?
    var title: String
    var pageColor: Color
    var healItemID1053: String? = nil   // 1053 M1 iPad 大图 backdrop/poster 死图报自愈
    @ViewBuilder var overlay: () -> Overlay
    @ObservedObject private var orient = PadOrientation1036.shared

    /// 1042 整链取图：主链全档（竖 w780/w342、横 details/w780）走
    /// PosterChain1023 严格按序，第三档轮得到；1046 起只有横屏主链
    /// 全真失败后竖图作最后兜底，竖屏失败占位重试不用横图。
    /// details 到位换链时旧图保留不闪占位（PosterChain 不清已上屏图）。
    private var chain1042: [URL?] {
        orient.portrait ? heroPosterChain1036(poster: poster, posterHi: posterHi)
                        : heroBackdropChain1042(backdrop: backdrop, detailsBackdrop: detailsBackdrop)
    }
    private var fallback1042: [URL?] {
        // 1046 用户定：竖屏大海报必须竖图，失败占位重试，不用横图兜底；
        // 横屏大海报没横图仍可用竖图最后兜底。
        orient.portrait ? []
                        : heroPosterChain1036(poster: poster, posterHi: posterHi)
    }
    private var ratio: CGFloat { orient.portrait ? 3 / 4 : 16 / 9 }   // 宽/高

    var body: some View {
        GeometryReader { g in
            let w = g.size.width, h = w / ratio
            ZStack(alignment: .bottom) {
                // 1042 竖图顶对齐真实现：走 PosterChain fillTop（内部 overlay
                // 顶对齐 fill，只裁底部不裁头）；原 PosterImage 居中 fill
                // 上下等量裁。横图同比例 fill 不裁。渐隐改 mask 透出下方
                // 真实取色背景，不再渐隐到实色 pageColor 露色带。
                Group {
                    PosterChain1023(urls: chain1042, title: title, bare1023: true,
                                    fillTop1023: orient.portrait, strict1028: true,
                                    fallback1040: fallback1042, healItemID1050: healItemID1053)   // 1053 M1
                        .frame(width: w, height: h)
                        .clipped()
                    LinearGradient(colors: [.clear, .black.opacity(0.28)], startPoint: .center, endPoint: .bottom)
                }
                .mask(LinearGradient(stops: [
                    .init(color: .black, location: orient.portrait ? 0.60 : 0.55),
                    .init(color: .black.opacity(0.45), location: 0.82),
                    .init(color: .clear, location: 1.0)
                ], startPoint: .top, endPoint: .bottom))
                overlay()
                    .padding(.horizontal, orient.portrait ? 26 : 44)
                    .padding(.bottom, h * 0.04)
            }
            .frame(width: w, height: h)
            .animation(.easeInOut(duration: 0.25), value: orient.portrait)
        }
        .aspectRatio(ratio, contentMode: .fit)
        .ignoresSafeArea(edges: [.top, .horizontal])
        .onAppear { orient.refresh() }
        // 1041 旋转后几何先变、界面方向此时已更新，重读一次定案；
        // 分屏拖动也触发，但读的是界面方向不看宽高，不切通道。
        .onGeometryChange(for: CGSize.self) { $0.size } action: { _ in orient.refresh() }
    }
}

struct HeroCarousel: View {
    let items: [LibraryItem]
    /// 首页顶到状态栏下；品牌页放在 logo 下面，不顶上去
    var underStatusBar = true
    /// 1.23.252 背景同步轮播：给了就把位置和图片报给独立背景层
    var sync: HeroSync? = nil
    /// 1.23.254：ScrollView 实际给内容加的顶部内边距（onScrollGeometryChange 量到的）。
    /// 原来固定减 safeTop，返回页面后有时内边距变成 0，海报就被多推上去一截（用户 IMG_5453）
    var topInset: CGFloat? = nil
    /// 796 开屏盖着期间暂停自动轮播并停在第一张（落位图同张同位，淡出不重影）；
    /// 开屏结束 paused 变 false，计时从头开始。品牌页不传、照常轮播。
    var paused796 = false
    /// 1038 首页 iPad 顶部大海报（品牌页不传、原口径）
    var padHero1038 = false
    @ObservedObject private var orient1036 = PadOrientation1036.shared
    @State private var page = 0
    @State private var logos: [String: URL] = [:]
    @State private var precaching1023: Set<URL> = []
    @State private var metas: [String: TMDBDetails] = [:]
    @State private var measuredW1042: CGFloat = 0   // 1042 实际内容宽，heroH 与 slide 同口径
    /// Poster-shaped hero (≈2:3 like VidHub), never more than ~2/3 of the screen; runs up under the status bar.
    private var safeTop: CGFloat {
        guard underStatusBar else { return 0 }
        return (UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.keyWindow?.safeAreaInsets.top) ?? 0
    }
    private var heroH: CGFloat {
        // VidHub: poster fills the width and its bottom (dots) sits at ≈1.47 × width from the screen top
        // 1003 iPad hero 限高（用户998包横竖屏截图）：原 max(360, min(w*0.56, h*0.62))
        // 横屏1194×834≈537pt(64%屏高)竖版海报scaledToFill上下裁头、竖屏834×1194≈491pt(41%)占快半屏。
        // 改横屏 min(w*0.40, h*0.48)≈420pt、竖屏 min(w*0.44, h*0.36)≈391pt，图改完整显示（slide内fit+同图模糊铺底）。
        let s = Device.windowSize
        // 1042 heroH 与 slide 共用实测宽（首帧未测到才用窗口宽兜底），
        // 分屏/侧栏时不再高度按整窗、图按窄宽两张口径。
        let w1042 = measuredW1042 > 0 ? measuredW1042 : s.width
        if padHero1038, padHeroActive1042(width: w1042) {
            return padHeroHeight1042(width: w1042, portrait: orient1036.portrait)
        }
        if Device.isPad {
            // 1023 M12 iPad 分屏窄窗（<600）按手机竖图口径并限高，原公式按整窗算
            // 高、图按窄宽 fill 裁成竖条；regular 原 1003 公式不动。
            if s.width < 600 { return min(s.width * 1.58, s.height * 0.72) + safeTop }
            if s.width > s.height { return max(320, min(s.width * 0.40, s.height * 0.48)) + safeTop }
            return max(320, min(s.width * 0.44, s.height * 0.36)) + safeTop
        }
        // 1023 M11 手机横屏：原 min(w,h)*1.58 超屏高、竖版海报 fill 上下裁标题；
        // 横屏限高 94% 屏高并改 backdrop 优先（slide 内），竖屏原公式不动。
        if s.width > s.height { return s.height * 0.94 }
        // 1.23.204（用户 IMG_5308）：海报按 2:3 完整显示，顶边贴屏幕顶，不再上移裁掉标题
        return min(s.width, s.height) * 1.58
    }

    // 1026 编译修复：轮播 body 拆命名子视图 + id/内边距显式类型
    private var heroIDs1026: [String] { items.map(\.id) }
    private var autoID1026: String { "\(items.count)-\(paused796)" }
    private var topPad1026: CGFloat { underStatusBar ? (topInset ?? safeTop) : 0 }
    private var bgURLs1026: [URL?] { items.map(bgURL) }

    private func pager1026(width w: CGFloat) -> some View {
                    TabView(selection: $page) {
                        ForEach(Array(items.enumerated()), id: \.element.id) { i, it in
                            NavigationLink(value: DetailRoute(it, "hero")) { slide(it, width: w) }
                                .buttonStyle(.plain)
                                .onGeometryChange(for: CGFloat.self) { $0.frame(in: .named("heroPager")).minX } action: { x in
                                    // 拖动中每帧都报：pos = i - x/w，和海报位置完全一致
                                    guard let sync, w > 0, abs(x) < w else { return }
                                    let p = CGFloat(i) - x / w
                                    if abs(sync.pos - p) > 0.001 { sync.pos = p }
                                }
                                .tag(i)
                        }
                    }
                    .tabViewStyle(.page(indexDisplayMode: .never))
                    .coordinateSpace(name: "heroPager")
                    .ignoresSafeArea(edges: .top)   // 1.23.211：分页 TabView 会给每页加状态栏内边距，海报被压到状态栏下方
    }

    private var dots1026: some View {
                    HStack(spacing: 7) {
                        ForEach(items.indices, id: \.self) { i in
                            Circle().fill(.white.opacity(i == page ? 0.95 : 0.35)).frame(width: 6, height: 6)
                        }
                    }
                    .padding(.bottom, 4)
    }

    var body: some View {
        if !items.isEmpty {
            GeometryReader { geo in
                let w = geo.size.width
                ZStack(alignment: .bottom) {
                    pager1026(width: w)
                    if !(padHero1038 && padHeroActive1042(width: w)) { dots1026 }
                }
                .onGeometryChange(for: CGFloat.self) { $0.size.width } action: { v in
                    if abs(measuredW1042 - v) > 0.5 { measuredW1042 = v }
                }
            }
            .frame(height: heroH)
            .animation(.easeInOut(duration: 0.25), value: orient1036.portrait)   // 1042 旋转高度与图同步动画，不瞬跳
            .padding(.top, -topPad1026)
            .task(id: heroIDs1026) { sync?.set(bgURLs1026) }
            .onChange(of: page) { _, p in
                // 自动轮播 / 点到另一页：背景跟着同一段动画淡过去
                guard let sync, abs(sync.pos - CGFloat(p)) > 0.01 else { return }
                withAnimation(.easeInOut(duration: 0.6)) { sync.pos = CGFloat(p) }
            }
            .onChange(of: orient1036.portrait) { _, _ in
                // 1042 旋转后背景喂图/预缓存跟方向走（竖屏竖海报、横屏横图）
                sync?.set(bgURLs1026)
                Task { await precacheHero1023() }
            }
            .task(id: heroIDs1026) {
                for it in items where metas[it.id] == nil {
                    if let id = TMDB.detailsId(it), let d = await TMDB.details(id: id, tv: it.isTV) { metas[it.id] = d }   // 1.23.168 本地 NFO 条目用 NFO/路径里的 tmdb id
                }
                // 1023 M10 背景喂图跟 slide 同链首：posterHi 到位后背景同步换，
                // 不再背景 poster 色 / hero posterHi 图对不上（poster nil 时尤其）。
                sync?.set(bgURLs1026)
                await precacheHero1023()
            }
            .task(id: heroIDs1026) { await precacheHero1023() }
            .onChange(of: paused796) { _, p in
                // 796 开屏开始/期间 items 换批（preview→完整片库）也钉回第一张，
                // 与开屏落位图对齐；无动画，下层在黑盖下不露面
                if p, page != 0 { var t = Transaction(); t.disablesAnimations = true; withTransaction(t) { page = 0 } }
            }
            .task(id: autoID1026) {
                guard !paused796 else { return }   // 796 开屏期不计时，结束才从头 7 秒
                while !Task.isCancelled {
                    try? await Task.sleep(nanoseconds: 7_000_000_000)
                    if Task.isCancelled { return }
                    if items.count > 1 { withAnimation(.easeInOut(duration: 0.6)) { page = (page + 1) % items.count } }
                }
            }
        }
    }
    /// 1042 背景/预缓存喂图 = 当前方向 slide 链首同一张：iPad 大海报
    /// 竖屏喂竖海报、横屏喂横图（原恒 backdrop，竖屏背景色对不上、
    /// 竖海报没预缓存现下闪占位）；手机/分屏窄窗原链口径不变。
    private func bgURL(_ it: LibraryItem) -> URL? {
        let w1042 = measuredW1042 > 0 ? measuredW1042 : Device.windowSize.width
        if padHero1038, padHeroActive1042(width: w1042) {
            let chain1042 = orient1036.portrait
                ? heroPosterChain1036(poster: it.poster, posterHi: metas[it.id]?.posterHi)
                : heroBackdropChain1042(backdrop: it.backdrop, detailsBackdrop: metas[it.id]?.backdrop)
            return firstArt1031(chain1042)
        }
        return heroChain1023(poster: it.poster, backdrop: it.backdrop, posterHi: metas[it.id]?.posterHi,
                             detailsBackdrop: metas[it.id]?.backdrop).compactMap { $0 }.first
    }

    /// 1023 M15 hero 预缓存：原后台只预缓存 poster，轮播到 posterHi/backdrop
    /// 时现下闪糊/闪占位。hero 链首图缺盘时后台低优先补下（不记失败账，
    /// 真失败由链视图自己重试记账），下好 PosterBus 通知在屏 slide 换图。
    private func precacheHero1023() async {
        var seen = Set<URL>()
        for it in items {
            if Task.isCancelled { return }
            guard let u = bgURL(it), seen.insert(u).inserted, !precaching1023.contains(u),
                  ["http", "https"].contains(u.scheme?.lowercased() ?? ""),
                  (u.host ?? "").lowercased() != "local.hark",
                  !PosterCache.onDisk(u), PosterCache.shared.cached(u) == nil,
                  !ScrapeFailures.shared.blocked(.image(u)) else { continue }
            precaching1023.insert(u)
            _ = await PosterCache.fetch(u, attempts: 1, background: true)
            precaching1023.remove(u)
        }
    }

    // 1026 编译修复：slide 拆图层/文字层子视图 + 取图链/简介显式类型
    private func chain1026(_ it: LibraryItem, _ d: TMDBDetails?, width: CGFloat) -> [URL?] {
        return heroChain1023(poster: it.poster, backdrop: it.backdrop, posterHi: d?.posterHi,
                             detailsBackdrop: d?.backdrop)
    }

    private func overview1026(_ it: LibraryItem, _ d: TMDBDetails?) -> String? {
        if MetaSource.douban, let intro = it.dbIntro, !intro.isEmpty { return intro }
        if let o = d?.overview, !o.isEmpty { return o }
        return it.overview
    }

    private func slideArt1026(_ it: LibraryItem, _ d: TMDBDetails?, width: CGFloat) -> some View {
        // 1.23.167（用户：多出一截很奇怪）：撤销 1.23.89，海报直接铺到屏幕最顶，不再有状态栏后的模糊延伸
        // 1023 H3 兜底链：posterHi 失败回 w500、poster nil/dead 回 backdrop，
        // backdrop-only 完整显示+模糊铺底不再竖条；iPad regular 横图优先、
        // 分屏窄窗/手机横屏按宽高选链（M11/M12）。1003 完整显示口径由链视图承接。
        let padWide: Bool = Device.isPad && width >= 600
        let landscape: Bool = width > heroH
        let chain: [URL?] = chain1026(it, d, width: width)
        return ZStack(alignment: .top) {
                // 1030 主页轮播 hero 原版口径：同图 posterHi 竖海报先、完整显示
                // 不 fill 裁人、兜底后重试换回；iPad 口径不变
                PosterChain1023(urls: chain, bare1023: true, hero1030: !Device.isPad, healItemID1050: it.id)   // 1053 M1
                    .frame(width: width, height: padWide || landscape ? heroH : min(heroH, width * 1.5))
                    .clipped()
            }
            .frame(width: width, height: heroH, alignment: .top)
            .background(sync == nil ? HomeStyle.bg : .clear)
            .clipped()
            .detailZoomSource(DetailRoute(it, "hero").src, cornerRadius: 0)     // 1.23.252 大海报 → 详情页 zoom
                .overlay(sync == nil ? LinearGradient(stops: [.init(color: .clear, location: 0), .init(color: .clear, location: 0.45),
                                                .init(color: HomeStyle.bg.opacity(0.85), location: 0.78), .init(color: HomeStyle.bg, location: 1)],
                                        startPoint: .top, endPoint: .bottom) : nil)
                // 有同步背景时：海报底部渐隐进背景（不再盖一块实色），文字下面加一点暗色托底
                .mask(LinearGradient(stops: [.init(color: .black, location: 0), .init(color: .black, location: 0.5),
                                                .init(color: sync == nil ? .black : .clear, location: 0.92)], startPoint: .top, endPoint: .bottom))
    }

    private func slideText1026(_ it: LibraryItem, _ d: TMDBDetails?, width: CGFloat) -> some View {
            VStack(spacing: 10) {
                if let logo = it.logo ?? d?.logo {
                    // 1023 H5 logo 加载失败回文字标题，不再留空
                    LogoImage(url: logo, healItemID1053: it.id) { title(it) }   // 1.23.168 本地 logo；1053 M1 死图自愈
                    .frame(maxWidth: width * 0.62, maxHeight: 84)
                    .shadow(color: .black.opacity(0.4), radius: 6)
                } else {
                    title(it)
                }
                meta(it, d)
                if let o = overview1026(it, d), !o.isEmpty {
                    Text(o).font(.footnote).foregroundStyle(.white.opacity(0.85))
                        .lineLimit(2).multilineTextAlignment(.center)
                        .padding(.horizontal, 18)
                }
            }
            .padding(.bottom, 26)
    }

    /// 1037 iPad 首页 overlay 元信息行：年 | 国家 | 类型（用户代码口径，无评分）
    private func padMeta1037(_ it: LibraryItem, _ d: TMDBDetails?) -> String {
        var parts: [String] = []
        if let y = it.year { parts.append(String(y)) }
        if let c = d?.countries.first ?? it.countries?.first { parts.append(c) }
        if let g = (d?.genres ?? it.genres)?.first { parts.append(g) }
        return parts.joined(separator: " | ")
    }

    private func slide(_ it: LibraryItem, width: CGFloat) -> some View {
        let d = metas[it.id]
        // 1038 iPad 首页顶部大海报（用户定版代码）：竖屏竖图/横屏横图、
        // 底部渐隐到 HomeStyle.bg、标题26/元信息13/简介11/圆点压渐隐区。
        if padHero1038, padHeroActive1042(width: width) {
            return AnyView(
                PadHero1036(poster: it.poster, posterHi: d?.posterHi,
                            backdrop: it.backdrop, detailsBackdrop: d?.backdrop,
                            title: it.title, pageColor: HomeStyle.bg, healItemID1053: it.id) {   // 1053 M1
                    VStack(spacing: 10) {
                        Text(it.title).font(.system(size: 26, weight: .bold)).lineLimit(2)
                            .multilineTextAlignment(.center)
                        let meta1037 = padMeta1037(it, d)
                        if !meta1037.isEmpty {
                            Text(meta1037).font(.system(size: 13, weight: .semibold)).opacity(0.9)
                        }
                        if let o = overview1026(it, d), !o.isEmpty {
                            Text(o).font(.system(size: 11)).lineLimit(2)
                                .multilineTextAlignment(.center).opacity(0.85)
                                .frame(maxWidth: 820)
                        }
                        dots1026
                    }
                    .foregroundStyle(.white)
                }
                .frame(width: width, height: heroH)
                .contentShape(Rectangle())
                .detailZoomSource(DetailRoute(it, "hero").src, cornerRadius: 0)
                .ignoresSafeArea(edges: .top)
            )
        }
        return AnyView(ZStack(alignment: .bottom) {
            slideArt1026(it, d, width: width)
            slideText1026(it, d, width: width)
        }
        .frame(width: width, height: heroH)
        .contentShape(Rectangle())
        .ignoresSafeArea(edges: .top)
        )
    }
    private func title(_ it: LibraryItem) -> some View {
        Text(it.title).font(.system(size: 26, weight: .heavy)).multilineTextAlignment(.center).lineLimit(2)
            .padding(.horizontal, 24).shadow(color: .black.opacity(0.5), radius: 6)
    }

    private func meta(_ it: LibraryItem, _ d: TMDBDetails?) -> some View {
        var parts: [String] = []
        if let y = it.year { parts.append(String(y)) }
        if let c = d?.countries.first ?? it.countries?.first { parts.append(c) }
        if let g = (d?.genres ?? it.genres)?.first { parts.append(g) }
        let ps = parts
        let hasRating1026: Bool = (it.shownRating ?? 0) > 0   // 1026 编译修复：三元条件拆中间值
        return HStack(spacing: 7) {
            if let r = it.shownRating, r > 0 {
                HStack(spacing: 2) { Image(systemName: "star.fill").foregroundStyle(.yellow); Text(String(format: "%.1f", r)) }
            }
            ForEach(Array(ps.enumerated()), id: \.offset) { i, p in
                if i > 0 || hasRating1026 { Text("|").foregroundStyle(.white.opacity(0.5)) }
                Text(p)
            }
        }
        .font(.footnote.weight(.semibold))
        .shadow(color: .black.opacity(0.4), radius: 3)
    }
}

// MARK: - Cards

extension Notification.Name {
    static let categoryChanged = Notification.Name("lib.categoryChanged")
    /// 1.23.176 编辑信息保存后：列表页立刻用新片库刷新（不等 2 秒防抖、不被 MenuGate 挡住）
    static let itemEdited = Notification.Name("lib.itemEdited")
    static let userMoved = Notification.Name("lib.userMoved")   // 1.23.180
    static let menuGateFlush = Notification.Name("home.menuGateFlush")
}

/// 「移到分类」菜单：长按海报，或详情页 ⋯
struct CategoryMenuItems: View {
    let item: LibraryItem
    var flat = false      // long-press menu: list categories directly (a nested submenu draws a second panel behind it)
    @State private var tick = 0
    var body: some View {
        let _ = tick
        let cur = Groupings.category(item)
        let manual = Groupings.categoryOverride(item.id) != nil
        // 1.23.183：长按和详情页 ⋯ 都只放一项，点了弹面板（长菜单会跳）
        let _ = manual
        Button { let it = item; DispatchQueue.main.asyncAfter(deadline: .now() + 0.4) { CategoryPicker.shared.item = it } } label: {
            Label("移到分类（当前：\(cur.name)）", systemImage: "folder.badge.gearshape")
        }
        .onReceive(NotificationCenter.default.publisher(for: .categoryChanged)) { _ in tick += 1 }
    }
    /// 1.23.81：分组显示（影视 / 节目 / 厂牌），带图标
    static let groups: [(String, [Groupings.Category])] = [
        ("影视", [.movie, .tv, .animeMovie, .anime, .shortDrama]),
        ("节目", [.variety, .doc, .concert, .bl, .other]),
        ("厂牌", [.marvel, .dc, .disney, .disneyplus, .nick, .cn, .dreamworks, .ghibli, .muppets, .snoopy, .netflix, .hbo]),
    ]
    @ViewBuilder private func items(cur: Groupings.Category, manual: Bool) -> some View {
            ForEach(Array(Self.groups.enumerated()), id: \.offset) { i, g in
                Section(i == 0 ? "移到分类（当前：\(cur.name)）· \(g.0)" : g.0) {
                    ForEach(g.1, id: \.self) { c in
                        Button { Groupings.setCategory(item.id, c) } label: {
                            Label(c.name, systemImage: c == cur ? "checkmark" : c.icon)
                        }
                    }
                }
            }
            if manual {
                Section {
                    Button { Groupings.setCategory(item.id, nil) } label: {
                        Label("恢复自动分类（\(Groupings.autoCategory(item).name)）", systemImage: "arrow.uturn.backward")
                    }
                }
            }
    }
}

struct DisneySubMenuItems: View {
    let item: LibraryItem
    var studio: Groupings.Studio = .disney
    var body: some View {
        let cur = Groupings.studioSub(item, studio)
        Section("\(studio.name) 子分类（当前：\(studio.subName(cur))）") {
            ForEach(studio.subs, id: \.self) { c in
                Button { Groupings.setStudioSub([item.id], c, studio) } label: {
                    if c == cur { Label(studio.subName(c), systemImage: "checkmark") } else { Text(studio.subName(c)) }
                }
            }
        }
    }
}

/// 1.23.44 主页「电视剧」的地区，长按可手动改
struct TVRegionMenuItems: View {
    let item: LibraryItem
    var body: some View {
        let cur = Groupings.tvRegion(item)
        Section("地区（当前：\(cur.name)）") {
            ForEach(Groupings.TVRegion.allCases, id: \.self) { r in
                Button { Groupings.setTVRegion([item.id], r) } label: {
                    if r == cur { Label(r.name, systemImage: "checkmark") } else { Text(r.name) }
                }
            }
            if Groupings.tvRegionOverride(item.id) != nil {
                Button("恢复自动判断") { Groupings.setTVRegion([item.id], nil) }
            }
        }
    }
}

struct BLSubMenuItems: View {
    let item: LibraryItem
    var body: some View {
        let cur = Groupings.blSub(item)
        Section("BL 子分类（当前：\(cur.name)）") {
            ForEach(Groupings.BLSub.allCases, id: \.self) { c in
                Button { Groupings.setBLSub([item.id], c) } label: {
                    if c == cur { Label(c.name, systemImage: "checkmark") } else { Text(c.name) }
                }
            }
        }
    }
}

extension View {
    func categoryMenu(_ item: LibraryItem) -> some View {
        // Lift in place (no custom preview, which iOS centres on screen); preview shape = the tile itself.
        self.contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 12, style: .continuous))
            .lockedContextMenu {
                Group {
                    // 1026 编译修复：分类只算一次拆中间值，菜单内容不变
                    let cat1026 = Groupings.category(item)
                    if Groupings.isBL(item) { BLSubMenuItems(item: item) }
                    // 1.23.41：所属品牌（11 个之一）或短剧漫剧的子分类
                    if let st = Groupings.Studio(category: cat1026) { DisneySubMenuItems(item: item, studio: st) }
                    if cat1026 == .tv { TVRegionMenuItems(item: item) }
                    else if let st = Groupings.Studio(category: cat1026), st != .short, Groupings.studioSub(item, st) == .tv { TVRegionMenuItems(item: item) }
                    CategoryMenuItems(item: item, flat: true)
                }
            }
    }
}

struct WideTile: View {
    let item: LibraryItem
    var width: CGFloat = Device.isPad ? 240 : 168      // 1.23.43 稍小（用户）
    var zoomID: String? = nil       // 1.23.252 详情页 zoom 转场来源
    var home1036 = false            // 1036 首页卡：竖海报完整显示+同图模糊填两侧
    // 1026 编译修复：副标题集合表达式拆显式类型
    private var sub1026: String {
        let parts: [String?] = [item.year.map(String.init), (item.genres ?? item.dbGenres)?.first]
        return parts.compactMap { $0 }.joined(separator: " · ")
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 4) {
            // 1044 首页最近更新：手机/iPad 都横图 backdrop 优先填满横框、竖海报失败兜底
            PosterChain1023(urls: home1036 ? wideChain1040(item) : itemArtChain1031(item),
                            title: item.title, strict1028: home1036 || !Device.isPad,
                            fallback1040: home1036 ? wideFallback1040(item) : (Device.isPad ? homeCardChain1036(item) : backdropChain1040(item)),
                            healItemID1050: item.id)   // 1053 M1 backdrop 死图自愈通道
                .frame(width: width, height: width * 0.5625)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .detailZoomSource(zoomID, cornerRadius: 12)
                .contentShape(.contextMenuPreview, RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text(item.title).font(.subheadline.weight(.medium)).lineLimit(1).padding(.top, 4)
            Text(sub1026.isEmpty ? " " : sub1026).font(.caption).foregroundStyle(.secondary).lineLimit(1)
        }
        .frame(width: width, alignment: .leading)
    }
}

struct PosterTile: View {
    let item: LibraryItem
    var width: CGFloat = 112
    var zoomID: String? = nil       // 1.23.252 详情页 zoom 转场来源
    var home1036 = false            // 1036 首页卡：iPad 也走竖海报链
    // 1026 编译修复：角标拆命名子视图 + 副标题三元拆显式类型
    private var subtitle1026: String {
        if item.isTV { return "共\(max(1, item.seasons.count))季" }
        return item.year.map { String($0) } ?? "电影"
    }
    @ViewBuilder private var ratingOverlay1026: some View {
                    if let r = item.shownRating, r > 0 {
                        Text(String(format: "%.1f", r)).font(.caption.weight(.heavy)).foregroundStyle(.white)
                            .shadow(color: .black, radius: 3).padding(6)
                    }
    }
    @ViewBuilder private var watchedOverlay1026: some View {
                    if ItemMarks.shared.watched.contains(item.id) {
                        Image(systemName: "checkmark.circle.fill").foregroundStyle(.white).shadow(radius: 2).padding(6)
                    }
    }
    @ViewBuilder private var matchingOverlay1026: some View {
                    // 1.23.38 边扫边出现：还没匹配到海报的先标「匹配中」
                    if item.tmdbId == nil, item.poster == nil, LibraryStore.shared.matching {
                        Text("匹配中").font(.caption2.weight(.semibold)).foregroundStyle(.white)
                            .padding(.horizontal, 6).padding(.vertical, 3)
                            .background(Color.black.opacity(0.55), in: Capsule()).padding(6)
                    }
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            // 1046 竖卡（首页书架/网格/搜索/精选全走此组件）只用竖海报：
            // 去掉 backdrop 最后兜底，竖图全链失败显占位重试。
            PosterChain1023(urls: homeCardChain1036(item), title: item.title,
                            fillOnly1027: true, strict1028: true, healItemID1050: item.id)
                .frame(width: width, height: width * 1.5)
                .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                .detailZoomSource(zoomID, cornerRadius: 12)
                .overlay(alignment: .bottomTrailing) { ratingOverlay1026 }
                .overlay(alignment: .topTrailing) { watchedOverlay1026 }
                .overlay(alignment: .topLeading) { matchingOverlay1026 }
            Text(item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text(subtitle1026)
                .font(.caption).foregroundStyle(.secondary)   // 758 搜索白底/主页深底都可读
        }
        .frame(width: width)
        .contentShape(Rectangle())        // taps land on this tile only
        .onAppear { LibraryStore.shared.markVisible(item.id, true) }      // 1.23.38 屏幕上的先匹配
        .onDisappear { LibraryStore.shared.markVisible(item.id, false) }
    }
}
struct ContinueCard: View {
    let entry: ContinueEntry
    var home1036 = false            // 1036 首页卡：still 兜底走竖海报不走横图
    // 1026 编译修复：进度区拆命名子视图 + 比例拆显式类型
    private var fraction1026: CGFloat { CGFloat(min(1, Double(entry.ms) / Double(max(1, entry.total)))) }
    private var progress1026: some View {
                VStack(spacing: 4) {
                    Spacer()
                    if entry.total > 0 {
                        Text("\(PlayerController.fmt(entry.ms)) / \(PlayerController.fmt(entry.total))")
                            .font(.caption2.monospacedDigit()).foregroundStyle(.white).shadow(radius: 2)
                            .frame(maxWidth: .infinity, alignment: .trailing)
                        GeometryReader { g in
                            ZStack(alignment: .leading) {
                                Capsule().fill(.white.opacity(0.3))
                                Capsule().fill(.white).frame(width: g.size.width * fraction1026)
                            }
                        }
                        .frame(height: 3)
                    }
                }
                .padding(10)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 6) {
            ZStack {
                // still（单集图）优先；1036 首页兜底竖海报，其余页原通道链
                PosterChain1023(urls: home1036
                    ? dedup1031([tmdbSize1023(entry.file.still, "w780"), entry.file.still] + homeCardChain1036(entry.item))
                    : episodeArtChain1031(still: entry.file.still, poster: entry.item.poster, backdrop: entry.item.backdrop),
                    title: entry.item.title, strict1028: home1036,
                    fallback1040: home1036 ? backdropChain1040(entry.item) : [],
                    healItemID1050: entry.item.id)   // 1055 继续观看卡补接自愈（原漏接）
                    .frame(width: 214, height: 120).clipped().contentShape(Rectangle())
                Image(systemName: "play.fill").font(.title3).foregroundStyle(.white)
                    .frame(width: 46, height: 46).glass(in: Circle())
                progress1026
            }
            .frame(width: 214, height: 120)
            .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
            Text(entry.item.title).font(.subheadline.weight(.semibold)).lineLimit(1)
            if entry.item.isTV {
                Text("第 \(entry.file.season ?? 1) 季 第 \(entry.file.episode ?? 0) 集").font(.caption).foregroundStyle(.white.opacity(0.6))
            }
        }
        .frame(width: 214)
    }
}
// 1.23.782 类型卡（用户代码）：去掉藏青底，海报横排 + 首张海报模糊取色当卡底
struct GenreCard: View {
    let bucket: Bucket
    var home1036 = false            // 1036 首页类型卡（1045 起全页同口径：竖海报统一大小）
    // 1045 类型卡统一大小（用户定）：手机/iPad、首页/类型桶页全同尺寸，
    // 卡 198×123，卡内三张竖海报同宽同高 2:3（(198-4)/3 ×1.5），少于三张空位同尺寸占位。
    static let cardW1045: CGFloat = 198
    static let cardH1045: CGFloat = 123
    static let posterW1045: CGFloat = (198 - 4) / 3
    static let posterH1045: CGFloat = posterW1045 * 1.5
    @State private var firstImage1040: UIImage? = nil   // 1040 卡底复用首张海报位已加载图
    @State private var firstID1040: String? = nil

    // 1026 编译修复：类型卡 body 拆命名子视图 + 取图集合显式类型
    private var artItems1026: [LibraryItem] {
        // 1045 全页只认竖海报（无竖图不进卡）；1046 竖图失败也不拿横图兜底。
        // 1050 改最近添加序 + 跳过已知死图（失败账封禁且无内存缓存）递补，
        // 不再恒选桶内原始库序前三张死图跨类型桶重复失败；全死才显死图
        // （失败触发自愈）。只扫最近 60 张，body 里不做磁盘 IO。
        let recent = bucket.items.filter { $0.poster != nil }
            .sorted { $0.added > $1.added }.prefix(60)
        func dead1050(_ it: LibraryItem) -> Bool {
            guard let p = it.poster else { return true }
            return ScrapeFailures.shared.blocked(.image(p)) && PosterCache.shared.cached(p) == nil
        }
        let alive = recent.filter { !dead1050($0) }
        return Array((alive.isEmpty ? Array(recent) : alive).prefix(3))
    }

    @ViewBuilder private var cardBG1026: some View {
            // 1040 卡底复用首张海报位上屏图放大模糊，不再第二份 PosterChain 重复加载同图；
            // 首图未到时先中性底（海报位本身有转圈占位，忙碌可见）。
            if let img = firstImage1040 {
                Color.clear.overlay {
                    Image(uiImage: img).resizable().aspectRatio(contentMode: .fill).allowsHitTesting(false)
                }
                .scaleEffect(1.6)
                .blur(radius: 22)
                .saturation(1.5)
                .brightness(-0.22)
                .frame(maxWidth: .infinity, maxHeight: .infinity)
                .clipped()
            } else {
                Color.white.opacity(0.08)
            }

    }

    @ViewBuilder private var cardPosters1026: some View {
        let artItems = artItems1026
            // 海报横排，下沿渐隐；1045 三张恒同尺寸 2:3，少于三张空位同尺寸占位不放大
            VStack(spacing: 0) {
                HStack(spacing: 2) {
                    ForEach(0..<3, id: \.self) { idx in
                        if idx < artItems.count {
                            let it = artItems[idx]
                            PosterChain1023(urls: homeCardChain1036(it), title: it.title,
                                            fillOnly1027: true, strict1028: true,
                                            fast1040: true, healItemID1050: it.id,
                                            onImage1040: idx == 0 ? { img in
                                                if firstID1040 == nil || firstID1040 == it.id {
                                                    firstID1040 = it.id; firstImage1040 = img
                                                }
                                            } : nil)
                                .frame(width: Self.posterW1045, height: Self.posterH1045)
                                .clipped()
                        } else {
                            Color.clear
                                .frame(width: Self.posterW1045, height: Self.posterH1045)
                        }
                    }
                }
                .mask(
                    LinearGradient(stops: [
                        .init(color: .black, location: 0.0),
                        .init(color: .black, location: 0.55),
                        .init(color: .clear, location: 1.0)
                    ], startPoint: .top, endPoint: .bottom)
                )
                Spacer(minLength: 0)
            }
            .frame(height: Self.cardH1045, alignment: .top)

    }

    private var cardScrim1026: some View {
            // 785 底部压暗 scrim（782 补）：亮海报时卡底模糊层仍浅、白字看不清，
            // 在海报层与文字层之间加底部渐变压暗，上部海报不受影响，尺寸/网格不变
            LinearGradient(stops: [
                .init(color: .clear, location: 0.0),
                .init(color: .clear, location: 0.34),
                .init(color: .black.opacity(0.38), location: 0.62),
                .init(color: .black.opacity(0.68), location: 1.0)
            ], startPoint: .top, endPoint: .bottom)
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .allowsHitTesting(false)
            .accessibilityHidden(true)

    }

    private var cardLabels1026: some View {
            // 名称 + 数量
            HStack(alignment: .firstTextBaseline) {
                Text(bucket.name)
                    .font(.system(size: 15, weight: .bold))
                    .lineLimit(1)
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 1)
                Spacer(minLength: 6)
                Text(bucket.items.count.formatted())
                    .font(.system(size: 12.5, weight: .semibold))
                    .monospacedDigit()
                    .opacity(0.92)
                    .shadow(color: .black.opacity(0.35), radius: 6, y: 1)
            }
            .foregroundStyle(.white)
            .padding(.horizontal, 12)
            .padding(.bottom, 9)
    }

    var body: some View {
        ZStack(alignment: .bottomLeading) {
            cardBG1026
            cardPosters1026
            cardScrim1026
            cardLabels1026
        }
        .frame(width: Self.cardW1045, height: Self.cardH1045)
        .onChange(of: artItems1026.first?.id, initial: true) { _, newID in
            if firstID1040 != newID { firstID1040 = newID; firstImage1040 = nil }
        }
        .clipShape(RoundedRectangle(cornerRadius: 18, style: .continuous))
        .overlay(
            RoundedRectangle(cornerRadius: 18, style: .continuous)
                .strokeBorder(.white.opacity(0.18), lineWidth: 0.5)
        )
        .shadow(color: .black.opacity(0.25), radius: 10, y: 6)
    }
}

// 976 电影 / 电视剧 / 其他 统计改胶囊（用户只改这三个，其余底部内容不动）：
// 居中名12/数20粗、高64、清玻璃胶囊，无图标（按预览图）
struct LibraryStatCard: View {
    let title: String
    let count: Int

    var body: some View {
        VStack(spacing: 2) {
            Text(title)
                .font(.system(size: 12))
                .opacity(0.7)
                .lineLimit(1).minimumScaleFactor(0.8)   // 983 窄屏缩字不截断
            Text(count.formatted())
                .font(.system(size: 20, weight: .bold))
                .monospacedDigit()
                .lineLimit(1)
                .minimumScaleFactor(0.7)
        }
        .frame(maxWidth: .infinity)
        .foregroundStyle(.white)
        .padding(.horizontal, 12)
        .padding(.vertical, 10)
        .frame(height: 64)
        .glass(in: Capsule())
        // 983 旁白合并读「电影 123」，不分两段；字号锁定靠主页
        // dynamicTypeSize(.large) 覆盖（942），此处数值不变
        .accessibilityElement(children: .combine)
        .accessibilityLabel("\(title) \(count.formatted())")
    }
}

// MARK: - "全部" pages

struct ItemGridView: View {
    let title: String
    let ids: [String]
    var bl = false
    var disney = false
    var studio: Groupings.Studio = .disney      // disney mode serves 迪斯尼 and Nickelodeon
    var groupCollections = false
    var sortByYear = false
    /// Not observed: while 数据同步中 the store publishes every few seconds, and re-filtering thousands of
    /// items on each publish froze this page (taps on 全部 seemed to do nothing). It refreshes from a
    /// 2-second-debounced snapshot instead.
    private var library: LibraryStore { LibraryStore.shared }
    @State private var pool: [LibraryItem] = []
    @State private var memoItems: [LibraryItem] = []
    @State private var memoEntries: [Entry] = []
    @AppStorage("grid.sort") private var sort = 0          // 0 添加时间 1 名称 2 评分 3 年份 (shared by every category)
    @AppStorage("grid.sortAsc") private var asc = false
    @State private var blTab: Groupings.BLSub? = nil
    @State private var disneyTab: Groupings.DisneySub? = nil
    @State private var regionTab: String? = nil
    @State private var tick = 0
    @State private var selecting = false
    @State private var stalePool: [LibraryItem]?
    @State private var selected = Set<String>()
    @State private var toast: String?
    /// 1.23.566 背景代表海报：当前列表（分类/子分类/排序后）第一张有图的海报，
    /// recompute 时更新；进子分类/返回全部时随列表变，背景交叉淡入跟随。
    @State private var bgURL566: URL? = nil

    private var items: [LibraryItem] { memoItems }
    private var entries: [Entry] { memoEntries }
    private func recompute() {
        let xs = computeItems()
        memoItems = xs
        memoEntries = computeEntries(xs)
        // 1.23.566 代表海报与轮播喂图同口径：iPad 用 backdrop、手机用 poster，缺一补另一
        let rep566 = xs.first { hasArt1031($0) }
        bgURL566 = rep566.flatMap { itemArtURL1031($0) }
    }
    private func computeItems() -> [LibraryItem] {
        let xs: [LibraryItem]
        if bl {
            let all = pool.filter(Groupings.isBL).sorted { $0.added > $1.added }
            xs = blTab.map { t in all.filter { Groupings.blSub($0) == t } } ?? all
        } else if disney {
            let all = pool.filter { Groupings.category($0) == studio.category }.sorted { $0.added > $1.added }
            xs = disneyTab.map { t in all.filter { Groupings.studioSub($0, studio) == t } } ?? all
        } else {
            let byId = Dictionary(pool.map { ($0.id, $0) }, uniquingKeysWith: { a, _ in a })
            var base = ids.compactMap { byId[$0] }
            // ids were fixed when the page opened: drop what was just moved to another category (移到分类)
            if let cat = Groupings.Category.allCases.first(where: { $0.name == title }) {
                base = base.filter { Groupings.category($0) == cat }
            }
            if let t = regionTab, let set = Groupings.regionTabs(title)?.first(where: { $0.0 == t })?.1 {
                xs = base.filter { set.contains(Groupings.region($0, title: title)) }
            } else { xs = base }
        }
        if sortByYear && sort == 0 { return xs.sorted { ($0.year ?? 9999, $0.title) < ($1.year ?? 9999, $1.title) } }
        let a = asc
        switch sort {
        case 1: return xs.sorted { let r = $0.title.localizedStandardCompare($1.title); return a ? r == .orderedAscending : r == .orderedDescending }
        case 2: return xs.sorted { a ? ($0.shownRating ?? 0, $0.title) < ($1.shownRating ?? 0, $1.title) : ($0.shownRating ?? 0, $1.title) > ($1.shownRating ?? 0, $0.title) }
        case 3: return xs.sorted { a ? ($0.year ?? 9999, $0.title) < ($1.year ?? 9999, $1.title) : ($0.year ?? 0, $1.title) > ($1.year ?? 0, $0.title) }
        default: return xs.sorted { a ? $0.added < $1.added : $0.added > $1.added }
        }
    }

    private enum Entry: Identifiable {
        case item(LibraryItem)
        case col(Int, String, [URL], [LibraryItem])   // 1023 合集图链：合集海报→各成员 poster/backdrop
        var id: String { switch self { case .item(let i): return i.id; case .col(let c, _, _, _): return "col-\(c)" } }
    }

    /// changes when the wall's order or contents change (sort, tab, search) → a fresh prefetch generation
    private var prefetchKey: Int {
        let e = entries
        var h = Hasher(); h.combine(e.count); for x in e.prefix(60) { h.combine(x.id) }
        return h.finalize()
    }
    private func prefetchPosters(from i: Int) {
        let e = entries
        guard i < e.count else { return }
        let urls = e[i..<min(e.count, i + 240)].compactMap { x -> URL? in
            switch x { case .item(let it): return homeCardURL1036(it); case .col(_, _, let p, _): return p.first }   // 1046 竖卡预取竖海报
        }
        PosterCache.shared.prefetch(urls)
    }

    /// Movies sharing a TMDB collection (2+ in this grid) fold into one tile at the first member's position.
    private func computeEntries(_ xs: [LibraryItem]) -> [Entry] {
        guard groupCollections, !selecting else { return xs.map { .item($0) } }
        var members: [Int: [LibraryItem]] = [:]
        for it in xs where !it.isTV { if let c = it.collectionId { members[c, default: []].append(it) } }
        var out: [Entry] = []; var done = Set<Int>()
        for it in xs {
            if !it.isTV, let c = it.collectionId, let m = members[c], m.count >= 2 {
                if done.insert(c).inserted {
                    let sorted = m.sorted { ($0.year ?? 9999) < ($1.year ?? 9999) }
                    // 1023 M14 合集图不再只取第一部：合集海报 dead/nil 时按成员序兜底
                    // 1046 合集竖卡只用竖海报：合集海报→成员竖海报，不拿成员 backdrop 兜底
                    var chain: [URL] = []
                    if let cp = it.collectionPoster { chain.append(cp) }
                    for m in sorted where chain.count < 5 {
                        if let u = m.poster, !chain.contains(u) { chain.append(u) }
                    }
                    out.append(.col(c, it.collectionName ?? it.title, chain, sorted))
                }
            } else { out.append(.item(it)) }
        }
        return out
    }

    // 1026 编译修复：网格页 body 拆命名子视图/工具栏 + 列定义/标题显式类型
    private var gridColumns1026: [GridItem] { [GridItem(.adaptive(minimum: 104, maximum: 150), spacing: 12)] }
    private var navTitle1026: String { selecting ? "已选 \(selected.count) 部" : (subTabName ?? title) }

    private func selectingCell1026(_ it: LibraryItem) -> some View {
                            Button { toggle(it.id) } label: {
                                PosterTile(item: it, width: 104)
                                    .opacity(selected.contains(it.id) ? 1 : 0.55)
                                    .overlay(alignment: .topTrailing) {
                                        Image(systemName: selected.contains(it.id) ? "checkmark.circle.fill" : "circle")
                                            .font(.title2).symbolRenderingMode(.palette)
                                            .foregroundStyle(.white, selected.contains(it.id) ? Color.pink : Color.black.opacity(0.35))
                                            .padding(6)
                                    }
                            }
                            .buttonStyle(.plain)
    }

    private func normalCell1026(_ it: LibraryItem) -> some View {
                            NavigationLink(value: DetailRoute(it, "grid")) { PosterTile(item: it, width: 104, zoomID: DetailRoute(it, "grid").src) }.buttonStyle(.plain)
                                .lockedContextMenu {
                                    Section { Button { selecting = true; selected = [it.id] } label: { Label("多选", systemImage: "checkmark.circle") } }
                                    Section {
                                        if bl { BLSubMenuItems(item: it) }
                                        if disney { DisneySubMenuItems(item: it, studio: studio) }
                                        if title.hasSuffix(" · 剧集") { TVRegionMenuItems(item: it) }
                                        CategoryMenuItems(item: it, flat: true)
                                    }
                                }
  
    }

    @ViewBuilder private func entryCell1026(idx: Int, e: Entry) -> some View {
                      Group {
                      switch e {
                      case .col(_, let name, let poster, let ms):
                        NavigationLink(value: ShelfRoute.collection(name, ms.map(\.id))) {
                            CollectionTile(name: name, posters: poster, count: ms.count, width: 104, healItemIDs1053: ms.map(\.id))   // 1053 M2
                        }.buttonStyle(.plain)
                      case .item(let it):
                        if selecting { selectingCell1026(it) } else { normalCell1026(it) }
                      }
                      }
                      // every ~2 rows scrolled, read the following screen's saved posters into memory ahead of time
                      .onAppear { if idx % 24 == 0 { prefetchPosters(from: idx + 24) } }
    }

    private var gridContent1026: some View {
                LazyVGrid(columns: gridColumns1026, spacing: 18) {
                    ForEach(Array(entries.enumerated()), id: \.element.id) { idx, e in
                      entryCell1026(idx: idx, e: e)
                    }
                }
                .padding(16)
                .padding(.bottom, 120)
                .task(id: prefetchKey) { prefetchPosters(from: 0) }
    }

    @ViewBuilder private var toast1026: some View {
            if let t = toast {
                Text(t).font(.footnote.weight(.semibold)).padding(.horizontal, 16).frame(height: 40)
                    .glass(in: Capsule()).padding(.bottom, selecting ? 100 : 40)
                    .task(id: t) { try? await Task.sleep(nanoseconds: 1_800_000_000); withAnimation { toast = nil } }
            }
    }

    @ToolbarContentBuilder private var gridToolbar1026: some ToolbarContent {
            if selecting {
                ToolbarItem(placement: .topBarLeading) {
                    Button { selected = selected.count == items.count ? [] : Set(items.map(\.id)) } label: {
                        Image(systemName: selected.count == items.count ? "circle.dashed" : "checklist").font(.system(size: 15, weight: .semibold))
                    }
                    .hit44(6)
                    .accessibilityLabel(selected.count == items.count ? "全不选" : "全选")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    Button { selecting = false; selected = [] } label: {
                        Image(systemName: "checkmark").font(.system(size: 15, weight: .bold))
                    }
                    .hit44(6)
                    .accessibilityLabel("完成")
                }
            } else {
                if subTabName != nil {
                    // inside one sub-category: back returns to the shelves of 「全部」, not out of the page
                    ToolbarItem(placement: .topBarLeading) {
                        Button { clearSub() } label: { Image(systemName: "chevron.left").font(.system(size: 16, weight: .semibold)) }
                            .hit44(6)
                            .accessibilityLabel("返回")
                    }
                }
                // icons only, small: the text 「选择」 made the top-right capsule too big
                ToolbarItem(placement: .topBarTrailing) {
                    Button { selecting = true; selected = [] } label: {
                        Image(systemName: "checkmark.circle").font(.system(size: 15, weight: .semibold))
                    }
                    .hit44(6)
                    .accessibilityLabel("选择")
                }
                ToolbarItem(placement: .topBarTrailing) {
                    LockedMenu {
                        sortButton(0, "添加时间", "最早在前", "最新在前")
                        sortButton(1, "名称", "A→Z", "Z→A")
                        sortButton(2, "评分", "低→高", "高→低")
                        sortButton(3, "年份", "从旧到新", "从新到旧")
                    } label: { Image(systemName: "arrow.up.arrow.down").font(.system(size: 14, weight: .semibold)) }
                    .hit44(6)
                    .accessibilityLabel("排序")
                    .menuActionDismissBehavior(.disabled)
                }
            }
    }

    var body: some View {
        ZStack(alignment: .bottom) {
            VideoPosterBackdrop566(url: bgURL566)   // 1.23.566 分类/子分类页背景按代表海报取色（自有引擎）
            ScrollView {
                // sub-category chip bar removed (user 2025-11-26): 「全部 · N」 on each shelf opens that sub-category
                if showShelves { subShelvesView } else { gridContent1026 }
            }
            if selecting { selectionBar }
            toast1026
        }
        .navigationTitle(navTitle1026)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .toolbar { gridToolbar1026 }
        .navigationBarBackButtonHidden(selecting || subTabName != nil)
        .foregroundStyle(.white)
        .dynamicTypeSize(.large)   // 942 分类网格页字号锁定
        .onReceive(NotificationCenter.default.publisher(for: .categoryChanged)) { _ in tick += 1 }
        .onAppear {
            if pool.isEmpty { pool = library.items; recompute() }
            else if !selecting, let p = stalePool { pool = p; stalePool = nil; recompute() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .itemEdited)) { _ in
            guard !selecting else { return }
            stalePool = nil; pool = library.items; recompute()
        }
        .onReceive(LibraryStore.shared.$items.dropFirst().debounce(for: .seconds(2), scheduler: RunLoop.main)) { xs in
            // while picking films to move, keep the wall still: a library publish (sync / enrich) rebuilt the
            // grid and threw the scroll back to the top. The fresh pool is applied when 选择 ends.
            // 长按菜单开着时同样先不动（1.23.38），菜单关掉后由 menuGateFlush 补上
            if selecting || MenuGate.busy { stalePool = xs } else { pool = xs; recompute() }
        }
        .onReceive(NotificationCenter.default.publisher(for: .menuGateFlush)) { _ in
            if !selecting, !MenuGate.busy, let p = stalePool { pool = p; stalePool = nil; recompute() }
        }
        .onChange(of: tick) { _, _ in recompute() }
        .onChange(of: blTab) { _, _ in recompute() }
        .onChange(of: disneyTab) { _, _ in recompute() }
        .onChange(of: regionTab) { _, _ in recompute() }
        .onChange(of: sort) { _, _ in recompute() }
        .onChange(of: asc) { _, _ in recompute() }
        .onChange(of: selecting) { _, on in
            if !on, let p = stalePool { pool = p; stalePool = nil }
            recompute()
        }
    }
    /// Tap a sort once = ascending (年份 从旧到新); tap it again = descending, and so on.
    private func sortButton(_ tag: Int, _ name: String, _ up: String, _ down: String) -> some View {
        Button {
            if sort == tag { asc.toggle() } else { sort = tag; asc = true }
        } label: {
            if sort == tag {
                Label("\(name)（\(asc ? up : down)）", systemImage: asc ? "arrow.up" : "arrow.down")
            } else {
                Text(name)
            }
        }
    }

    /// 「全部」 on a page with sub-categories: one shelf per sub-category, stacked like Home; a tab still shows the grid.
    private var showShelves: Bool {
        guard !selecting else { return false }
        if bl { return blTab == nil }
        if disney { return disneyTab == nil }
        if Groupings.regionTabs(title) != nil { return regionTab == nil }
        return false
    }
    private var subGroups: [(String, [LibraryItem])] {
        // 1026 编译修复：分组集合表达式拆显式类型中间值
        let xs = items
        if bl {
            let groups1026: [(String, [LibraryItem])] = Groupings.BLSub.allCases.map { c in (c.name, xs.filter { Groupings.blSub($0) == c }) }
            return groups1026.filter { !$0.1.isEmpty }
        }
        if disney {
            let groups1026: [(String, [LibraryItem])] = studio.subs.map { c in (studio.subName(c), xs.filter { Groupings.studioSub($0, studio) == c }) }
            return groups1026.filter { !$0.1.isEmpty }
        }
        let defs = Groupings.regionTabs(title) ?? []
        let groups1026: [(String, [LibraryItem])] = defs.map { d in (d.0, xs.filter { d.1.contains(Groupings.region($0, title: title)) }) }
        return groups1026.filter { !$0.1.isEmpty }
    }
    private var subTabName: String? {
        if bl { return blTab?.name }
        if disney { return disneyTab.map { studio.subName($0) } }
        if Groupings.regionTabs(title) != nil { return regionTab }
        return nil
    }
    private func clearSub() {
        withAnimation(.easeInOut(duration: 0.2)) { blTab = nil; disneyTab = nil; regionTab = nil; selected = [] }
    }
    private func pickSub(_ name: String) {
        withAnimation(.easeInOut(duration: 0.2)) {
            if bl { blTab = Groupings.BLSub.allCases.first { $0.name == name } }
            else if disney { disneyTab = studio.subs.first { studio.subName($0) == name } }
            else { regionTab = name }
            selected = []
        }
    }
    // 1026 编译修复：子分类书架拆单行子视图 + 预取 id/URL 显式类型
    private var subPrefetchID1026: String {
        let ids: [String] = items.prefix(60).map(\.id)
        return ids.joined()
    }
    private var subPrefetchURLs1026: [URL] {
        items.prefix(60).compactMap { itemArtURL1031($0) }
    }

    private func subShelf1026(_ g: (String, [LibraryItem])) -> some View {
                VStack(alignment: .leading, spacing: 10) {
                    HStack {
                        Text(g.0).font(.title3.bold())
                        Spacer()
                        Button { pickSub(g.0) } label: {
                            HStack(spacing: 3) { Text("全部 · \(g.1.count)"); Image(systemName: "chevron.right") }
                                .font(.subheadline).foregroundStyle(.white.opacity(0.75))
                                .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain).hit44(12)   // 663 全部·N约20高扩命中44
                    }
                    .padding(.horizontal, 16)
                    ScrollView(.horizontal, showsIndicators: false) {
                        LazyHStack(alignment: .top, spacing: 12) {
                            ForEach(g.1.prefix(30)) { it in
                                NavigationLink(value: DetailRoute(it, "sub|" + g.0)) { PosterTile(item: it, width: Device.isPad ? 112 : 104, zoomID: DetailRoute(it, "sub|" + g.0).src) }.buttonStyle(.plain)
                                    .lockedContextMenu {
                                        if bl { BLSubMenuItems(item: it) }
                                        if disney { DisneySubMenuItems(item: it, studio: studio) }
                                        if title.hasSuffix(" · 剧集") { TVRegionMenuItems(item: it) }
                                        CategoryMenuItems(item: it, flat: true)
                                    }
                            }
                        }
                        .padding(.horizontal, 16)
                    }
                }
    }

    private var subShelvesView: some View {
        LazyVStack(alignment: .leading, spacing: 26) {
            ForEach(subGroups, id: \.0) { g in subShelf1026(g) }
        }
        .padding(.top, 16)
        .padding(.bottom, 120)
        // 1023 M17 子分类书架行预取前排图，横滑不闪占位
        .task(id: subPrefetchID1026) {
            let urls: [URL] = subPrefetchURLs1026
            PosterCache.shared.prefetch(urls)
        }
    }


    private func toggle(_ id: String) {
        if selected.contains(id) { selected.remove(id) } else { selected.insert(id) }
    }

    private var selectionBar: some View {
        // 1.23.183：多选移动改成和长按一样的分类面板（不再用长菜单）
        Button { openMoveSheet() } label: {
            Label(selected.isEmpty ? "先选择影片" : "移到分类（\(selected.count) 部）", systemImage: "folder.badge.gearshape")
                .font(.headline).frame(maxWidth: .infinity).frame(height: 54)
        }
        .buttonStyle(.plain)
        .disabled(selected.isEmpty)
        .glass(in: Capsule(), interactive: true)
        .padding(.horizontal, 24).padding(.bottom, 30)
    }

    private func openMoveSheet() {
        var extras: [(String, [CategoryPick.Extra])] = []
        if bl {
            extras.append(("BL 子分类", Groupings.BLSub.allCases.map { c in
                CategoryPick.Extra(name: c.name, icon: "heart") { moveSub(c) }
            } + [CategoryPick.Extra(name: "改回自动", icon: "arrow.uturn.backward") { moveSub(nil) }]))
        }
        if disney {
            let st = studio
            extras.append((st.name + " 子分类", st.subs.map { c in
                CategoryPick.Extra(name: st.subName(c), icon: "sparkles") { moveDisney(c) }
            } + [CategoryPick.Extra(name: "改回自动", icon: "arrow.uturn.backward") { moveDisney(nil) }]))
        }
        CategoryPicker.shared.pick = CategoryPick(ids: Array(selected), showRestore: true, extras: extras,
                                                  onPick: { c in move(to: c) })
    }
    private func moveSub(_ c: Groupings.BLSub?) {
        let ids = Array(selected)
        Groupings.setBLSub(ids, c)
        toast = c.map { "已把 \(ids.count) 部移到「BL · \($0.name)」" } ?? "已恢复 \(ids.count) 部的自动子分类"
        selected = []
        selecting = false
    }

    private func moveDisney(_ c: Groupings.DisneySub?) {
        let ids = Array(selected)
        Groupings.setStudioSub(ids, c, studio)
        toast = c.map { "已把 \(ids.count) 部移到「\(studio.name) · \(studio.subName($0))」" } ?? "已恢复 \(ids.count) 部的自动子分类"
        selected = []
        selecting = false
    }

    private func move(to c: Groupings.Category?) {
        let ids = Array(selected)
        Groupings.setCategory(ids, c)
        toast = c.map { "已把 \(ids.count) 部移到「\($0.name)」" } ?? "已恢复 \(ids.count) 部的自动分类"
        selected = []
        selecting = false
    }
}

struct BucketListView: View {
    let title: String
    let buckets: [Bucket]
    @Environment(\.horizontalSizeClass) private var hSize978
    /// 1.23.566 代表海报：第一个分类桶里第一张有图的海报（同 ItemGridView 口径）
    private var bgURL566: URL? {
        for b in buckets {
            if let it = b.items.first(where: { hasArt1031($0) }) {
                return itemArtURL1031(it)
            }
        }
        return nil
    }
    // 1026 编译修复：列定义/预取拆显式类型，body 不再内联三元集合表达式
    private var bucketColumns1026: [GridItem] {
        // 1045 类型卡统一大小：全端固定 198 宽列（手机 440 两列、窄屏一列居中，iPad 多列），不再自适应变宽
        return [GridItem(.adaptive(minimum: GenreCard.cardW1045, maximum: GenreCard.cardW1045), spacing: 11)]
    }
    private var bucketPrefetchID1026: String {
        let names: [String] = buckets.map(\.name)
        return names.joined()
    }
    private var bucketPrefetchURLs1026: [URL] {
        buckets.prefix(24).flatMap { $0.items.filter { $0.poster != nil }.prefix(3).compactMap { homeCardURL1036($0) } }   // 1045 预取与卡内竖海报一致
    }
    var body: some View {
        ZStack {
            VideoPosterBackdrop566(url: bgURL566)   // 1.23.566 类型等桶列表页背景按代表海报取色
            ScrollView {
                LazyVGrid(columns: bucketColumns1026, spacing: 11) {
                    ForEach(buckets) { b in
                        NavigationLink(value: ShelfRoute.items(b.name, b.items.map(\.id))) {
                            GenreCard(bucket: b)
                        }
                        .buttonStyle(.plain)
                    }
                }
                .padding(16)
                .padding(.bottom, 100)
            }
        }
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar(.visible, for: .navigationBar)
        .dynamicTypeSize(.large)   // 942 类型桶页字号锁定
        // 1023 M17 类型卡图预取，滚动不闪占位
        .task(id: bucketPrefetchID1026) {
            let urls: [URL] = bucketPrefetchURLs1026
            PosterCache.shared.prefetch(urls)
        }
    }
}
// MARK: - Search tab

struct LibrarySearchView: View {
    @EnvironmentObject var library: LibraryStore
    @Namespace private var detailNS      // 1.23.252 海报 ↔ 详情页 zoom 转场
    @State private var q = ""
    @State private var path818 = NavigationPath()   // 818 推入页恢复原（深）环境判定
    @AppStorage("search.history") private var historyRaw = ""
    @State private var picks: [String] = []          // 推荐观看 item ids

    private var history: [String] { historyRaw.isEmpty ? [] : historyRaw.components(separatedBy: "\n") }
    private func remember(_ t: String) {
        let t = t.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !t.isEmpty else { return }
        var h = history.filter { $0 != t }
        h.insert(t, at: 0)
        historyRaw = h.prefix(20).joined(separator: "\n")
    }
    private func shuffle() {
        let pool = library.items.filter { hasArt1031($0) }   // 1031 只进本通道有图
        let rated = pool.filter { ($0.shownRating ?? 0) >= 6.5 }
        let src = rated.count >= 9 ? rated : pool
        picks = Array(src.shuffled().prefix(9)).map(\.id)
    }

    /// Computed off the main thread after a short pause in typing, only when the query changes: filtering every
    /// title and 90k file names inside body, on each keystroke and each library publish during a scan, blocked the
    /// main thread until iOS killed the app (watchdog 0x8BADF00D, 2026-11-30).
    @State private var results: [LibraryItem] = []
    @State private var searching926 = false   // 926 防抖/过滤中不闪无结果
    @State private var searchTask: Task<Void, Never>?
    /// 1.23.189 阅读库（漫画 / 电子书）也一起搜，单独分区；点开直接进阅读器
    @State private var readResults: [ReadBook] = []
    @State private var readOpen: ReadOpen?
    private func runSearch() {
        searchTask?.cancel()
        let t = q.trimmingCharacters(in: .whitespaces)
        guard !t.isEmpty else { results = []; readResults = []; searching926 = false; return }
        // 933 新关键词先清旧结果，搜索中旧结果不可误点
        results = []; readResults = []
        searching926 = true
        let pool = library.items
        let books = ReadingStore.shared.books
        let bgmNames = ReadingSearch.extraNames(books)
        searchTask = Task {
            try? await Task.sleep(nanoseconds: 300_000_000)
            guard !Task.isCancelled else { return }
            let r = await Task.detached(priority: .userInitiated) { () -> [LibraryItem] in
                var out: [LibraryItem] = []
                for it in pool {
                    if Task.isCancelled { break }
                    if it.title.localizedCaseInsensitiveContains(t) || (it.originalTitle ?? "").localizedCaseInsensitiveContains(t)
                        || (it.genres ?? []).contains(where: { $0.localizedCaseInsensitiveContains(t) })
                        || it.files.contains(where: { $0.file.name.localizedCaseInsensitiveContains(t) }) { out.append(it) }
                }
                return out
            }.value
            guard !Task.isCancelled else { return }
            results = r
            readResults = await Task.detached(priority: .userInitiated) { ReadingSearch.match(books, t, extra: bgmNames) }.value
            searching926 = false
        }
    }

    private var tileWidth: CGFloat { Device.isPad ? 130 : max(90, (UIScreen.main.bounds.width - 32 - 24) / 3) }

    // 1026 编译修复：搜索页 body 拆命名子视图/显式类型中间值（历史/推荐/结果/阅读结果），
    // 只修编译不改布局颜色功能字号
    private var pickItems1026: [LibraryItem] { picks.compactMap { id in library.item(id) } }
    private var isQueryEmpty1026: Bool { q.trimmingCharacters(in: .whitespaces).isEmpty }
    private var picksColumns1026: [GridItem] {
        // 921 iPad 推荐多列，手机3列不动
        if Device.isPad { return [GridItem(.adaptive(minimum: 130, maximum: 160), spacing: 12)] }
        return Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)
    }
    private var resultColumns1026: [GridItem] { [GridItem(.adaptive(minimum: 104, maximum: 150), spacing: 12)] }
    private var searchPlacement1026: SearchFieldPlacement {
        Device.isPad ? .navigationBarDrawer(displayMode: .always) : .automatic
    }
    private var searchPrefetchID1026: String {
        let resultIDs: [String] = results.prefix(60).map(\.id)
        return resultIDs.joined() + "|" + picks.joined()
    }
    private var searchPrefetchURLs1026: [URL] {
        let ids: [String] = results.prefix(60).map(\.id) + picks
        let items: [LibraryItem] = ids.compactMap { library.item($0) }
        return items.compactMap { itemArtURL1031($0) }
    }
    private func groupCollections1026(_ t: String) -> Bool {
        let named1026: Bool = t == "电影" || t == "动画电影"
        let suffixed1026: Bool = t.hasSuffix(" · 电影") || t.hasSuffix(" · 动画电影")
        return MetaPrefs.movieSeries && (named1026 || suffixed1026)
    }

    private func historyChip1026(_ h: String) -> some View {
        Button { q = h; remember(h) } label: {
            Text(h).font(.subheadline).lineLimit(1)
                .padding(.horizontal, 16).frame(height: 38)
                .background(Color.black.opacity(0.06), in: Capsule())   // 758 白底历史 chip 浅灰
        }
        .buttonStyle(.plain).hit44(3)   // 663 历史chip38扩命中44
    }

    @ViewBuilder private var historySection1026: some View {
                            if !history.isEmpty {
                                HStack {
                                    Text("历史记录").font(.title3.bold())
                                    Spacer()
                                    Button { historyRaw = "" } label: { Image(systemName: "trash").font(.title3) }
                                        .buttonStyle(.plain).foregroundStyle(.secondary)
                                        .hit44(10)
                                        .accessibilityLabel("清除历史记录")
                                }
                                ChipFlow(spacing: 10) {
                                    ForEach(history, id: \.self) { h in historyChip1026(h) }
                                }
                                .padding(.bottom, 8)
                            }
    }

    @ViewBuilder private func picksSection1026(_ items: [LibraryItem]) -> some View {
                            if !items.isEmpty {
                                HStack {
                                    Text("推荐观看").font(.title3.bold())
                                    Spacer()
                                    Button { withAnimation { shuffle() } } label: {
                                        HStack(spacing: 4) { Text("换一批"); Image(systemName: "arrow.clockwise") }.font(.subheadline)
                                    }
                                    .buttonStyle(.plain).foregroundStyle(.secondary).hit44(12)   // 663 换一批约20高扩命中44
                                }
                                LazyVGrid(columns: picksColumns1026, spacing: 18) {   // 921 iPad 推荐多列，手机3列不动
                                    ForEach(items) { it in
                                        NavigationLink(value: DetailRoute(it, "picks")) { PosterTile(item: it, width: tileWidth, zoomID: DetailRoute(it, "picks").src) }.buttonStyle(.plain).categoryMenu(it)
                                    }
                                }
                            }
    }

    @ViewBuilder private func emptySearch1026(_ items: [LibraryItem]) -> some View {
                            if history.isEmpty && items.isEmpty {
                                // 921 历史与推荐都空时干净空状态，不造假数据（原整页白）
                                VStack(spacing: 10) {
                                    Image(systemName: "magnifyingglass").font(.system(size: 40)).foregroundStyle(.secondary)
                                    Text("搜索影片、剧集").font(.headline)
                                    Text("输入片名、类型或文件名开始搜索").font(.subheadline).foregroundStyle(.secondary)
                                }
                                .frame(maxWidth: .infinity).padding(.top, 80)
                            }
    }

    private var idleContent1026: some View {
        let items: [LibraryItem] = pickItems1026
        return VStack(alignment: .leading, spacing: 14) {
            historySection1026
            picksSection1026(items)
            emptySearch1026(items)
        }
        .padding(16)
        .frame(maxWidth: Device.isPad ? 1120 : .infinity)   // 921 iPad 内容封顶居中不拉满
        .frame(maxWidth: .infinity)
    }

    @ViewBuilder private var noResults1026: some View {
        if searching926 { ProgressView().padding(.top, 80).frame(maxWidth: .infinity) }   // 926 搜索中不闪无结果
        else { ContentUnavailableView.search(text: q).padding(.top, 60) }
    }

    @ViewBuilder private var resultsGrid1026: some View {
                        if !results.isEmpty {
                            LazyVGrid(columns: resultColumns1026, spacing: 18) {
                                ForEach(results) { it in
                                    NavigationLink(value: DetailRoute(it, "res")) { PosterTile(item: it, width: 104, zoomID: DetailRoute(it, "res").src) }.buttonStyle(.plain).categoryMenu(it)
                                        .simultaneousGesture(TapGesture().onEnded { remember(q) })
                                }
                            }
                            .padding(16)
                            .frame(maxWidth: Device.isPad ? 1120 : .infinity)   // 926 结果区同封顶居中
                            .frame(maxWidth: .infinity)
                        }
    }

    @ViewBuilder private func readSection1026(_ k: ReadKind) -> some View {
                            let bs = readResults.filter { $0.kind == k }
                            if !bs.isEmpty {
                                ReadingSearchSection(kind: k, books: bs) { b in remember(q); readOpen = ReadOpen(book: b, chapter: nil) }
                            }
    }

    @ViewBuilder private var resultsContent1026: some View {
        resultsGrid1026
        ForEach(ReadKind.allCases) { k in readSection1026(k) }
    }

    @ViewBuilder private var scrollContent1026: some View {
        if isQueryEmpty1026 {   // 926 全空格回历史/推荐，不停无结果页
            idleContent1026
        } else if results.isEmpty && readResults.isEmpty {
            noResults1026
        } else {
            resultsContent1026
        }
    }

    @ViewBuilder private func shelfDestination1026(_ r: ShelfRoute) -> some View {
        Group {
                    switch r {
                    case .items(let t, let ids): ItemGridView(title: t, ids: ids, groupCollections: groupCollections1026(t))
                    case .collection(let t, let ids): ItemGridView(title: t, ids: ids, sortByYear: true)
                    case .buckets(let t, let b): BucketListView(title: t, buckets: b)
                    case .bl: ItemGridView(title: "BL", ids: [], bl: true)
                    case .marvel: ItemGridView(title: "漫威", ids: [], disney: true, studio: .marvel)
                    case .disney: ItemGridView(title: "迪斯尼", ids: [], disney: true)
                    case .nick: ItemGridView(title: "尼克频道", ids: [], disney: true, studio: .nick)
                    case .cn: ItemGridView(title: "CN卡通", ids: [], disney: true, studio: .cn)
                    case .short: BrandPageView(studio: .short)     // 1.23.172 和迪斯尼一样：大海报 + 分类行 + 顶部 logo
                    case .music: MusicHomeView()
                    case .brand(let b): BrandPageView(studio: b)
                    }
        }
        .environment(\.colorScheme, .dark)
        .environment(\.isWhitePage758, false)
    }

    private var searchRoot1026: some View {
        ZStack {
            Color.white.ignoresSafeArea()   // 758 全局搜索白底（影视主页海报底不动；电子书搜索奶油另入口不动）
            ScrollView {
                scrollContent1026
            }
            .scrollDismissesKeyboard(.immediately)
        }
            .navigationTitle("搜索")
            .navigationBarBackButtonHidden(true)   // 518 无返回键，右滑返回
            // 921 iPad 与手机同款独立搜索页：强制导航栏下方搜索抽屉（默认 automatic 在 iPad regular 把搜索框塞导航栏右上角截断）；手机 automatic 不动
            .searchable(text: $q, placement: searchPlacement1026, prompt: "影片、剧集、类型、文件名")
            // 785 白底搜索页只设了浅色环境、没钉 tint，系统取消钮继承根部
            // .tint(.white) 白压白看不见；钉深 tint（浅色环境 primary=黑）。
            // 挂在 navigationDestination 之前，推入的详情页不继承此 tint。
            .tint(.black)   // 808 显式黑（primary 工具栏解析成白，取消钮白压白）
            // 818 浅色环境只挂搜索根页（原挂整个 NavigationStack，推入的
            // 详情/品牌/音乐全继承 light+白底标记串色）；推入页在 destination
            // 处显式重置 dark/false 恢复原环境，preferred 按 path 切换见栈外
            .environment(\.colorScheme, .light)   // 758 搜索页浅色外观
            .environment(\.isWhitePage758, true)   // 809 手动白底补标记给 glassRows/共用件
            .toolbarColorScheme(.light, for: .navigationBar, .tabBar)   // 809 导航/底栏深字
            .onChange(of: q) { _, _ in runSearch() }
            // 1023 M17 搜索结果/推荐图预取，滚动不闪占位
            .task(id: searchPrefetchID1026) {
                let urls: [URL] = searchPrefetchURLs1026
                PosterCache.shared.prefetch(urls)
            }
            .onSubmit(of: .search) { remember(q) }
            .onAppear { if pickItems1026.isEmpty { shuffle() } }   // 926 picks 条目被删光时重抽，不假空状态
            .onChange(of: library.items.count) { _, _ in if pickItems1026.isEmpty { shuffle() } }
            .fullScreenCover(item: $readOpen) { o in ReadingReaderHost(open: o) }
            // 818 推入页显式恢复原深色环境（详情自钉 preferred dark；
            // 品牌/网格/音乐原被栈级 light 串色，音乐页内自覆环境不受影响）
    }

    var body: some View {
        NavigationStack(path: $path818) {
            searchRoot1026
            .navigationDestination(for: LibraryItem.self) {
                DetailView(itemId: $0.id)
                    .environment(\.colorScheme, .dark)
                    .environment(\.isWhitePage758, false)
            }
            .detailRouteDestination()
            .navigationDestination(for: ShelfRoute.self) { r in shelfDestination1026(r) }
            .searchSwipeBackRoot518()
            .tapBlankDismissKeyboard801()   // 801 点空白收键盘
        }
        // 818 preferred 是呈现级：根页在顶才 light（状态栏深字），推入页
        // 切回 dark 恢复原环境；字号锁定/detailZoomNS 仍整栈（推入页也要）
        .preferredColorScheme(path818.isEmpty ? .light : .dark)
        .dynamicTypeSize(.large)   // 809 字号锁定不跟系统文字大小变
        .environment(\.detailZoomNS, detailNS)
    }
}

/// Wrapping row of chips sized to their own text (搜索历史).
struct ChipFlow: Layout {
    var spacing: CGFloat = 8
    func sizeThatFits(proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) -> CGSize {
        let maxW = proposal.width ?? .infinity
        var x: CGFloat = 0, y: CGFloat = 0, rowH: CGFloat = 0, widest: CGFloat = 0
        for v in subviews {
            let sz = v.sizeThatFits(.init(width: maxW, height: nil))
            if x > 0 && x + sz.width > maxW { x = 0; y += rowH + spacing; rowH = 0 }
            x += sz.width + spacing; rowH = max(rowH, sz.height); widest = max(widest, x - spacing)
        }
        return CGSize(width: proposal.width ?? widest, height: y + rowH)
    }
    func placeSubviews(in bounds: CGRect, proposal: ProposedViewSize, subviews: Subviews, cache: inout ()) {
        var x = bounds.minX, y = bounds.minY, rowH: CGFloat = 0
        for v in subviews {
            let sz = v.sizeThatFits(.init(width: bounds.width, height: nil))
            if x > bounds.minX && x + sz.width > bounds.maxX { x = bounds.minX; y += rowH + spacing; rowH = 0 }
            v.place(at: CGPoint(x: x, y: y), proposal: .init(sz))
            x += sz.width + spacing; rowH = max(rowH, sz.height)
        }
    }
}


/// A TMDB movie collection shown as one stacked poster in the 电影 grid.
struct CollectionTile: View {
    let name: String
    let posters: [URL]   // 1023 图链：合集海报→成员 poster/backdrop
    let count: Int
    var width: CGFloat = 104
    var healItemIDs1053: [String] = []   // 1053 M2 合集卡全链失败报成员自愈
    // 1026 编译修复：图链/角标拆显式类型与命名子视图
    private var chain1026: [URL?] { posters.map { $0 as URL? } }
    private var countBadge1026: some View {
        Text("\(count)").font(.caption.weight(.heavy).monospacedDigit()).foregroundStyle(.white)
            .padding(.horizontal, 7).frame(height: 22).background(Capsule().fill(.black.opacity(0.55))).padding(6)
    }
    var body: some View {
        VStack(alignment: .leading, spacing: 5) {
            ZStack {
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.12))
                    .frame(width: width - 16, height: width * 1.5).offset(y: -8)
                RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color.white.opacity(0.2))
                    .frame(width: width - 8, height: width * 1.5).offset(y: -4)
                PosterChain1023(urls: chain1026, title: name, fillOnly1027: true, strict1028: true, healItemIDs1053: healItemIDs1053)   // 1046 合集竖卡只竖海报；1053 M2 报自愈
                    .frame(width: width, height: width * 1.5)
                    .clipShape(RoundedRectangle(cornerRadius: 12, style: .continuous))
                    .overlay(alignment: .bottomTrailing) { countBadge1026 }
            }
            .padding(.top, 8)
            Text(name).font(.subheadline.weight(.semibold)).lineLimit(1)
            Text("\(count) 部电影").font(.caption).foregroundStyle(.white.opacity(0.6))
        }
        .frame(width: width)
        .contentShape(Rectangle())
    }
}


/// 1.23.64：片库还在后台读取时的首页占位（大图 + 两排海报的灰块），读完自动换成真内容。
struct HomeSkeleton: View {
    @State private var dim = false
    @ObservedObject private var orient1042 = PadOrientation1036.shared
    /// 1023 Low 骨架 hero 与真轮播同高（原 460 vs 真 ~695，读完跳高）：
    /// 同 HeroCarousel.heroH 公式 + 同负 top padding 顶到屏顶。
    private var heroH1023: CGFloat {
        let s = Device.windowSize
        let safeTop = (UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.keyWindow?.safeAreaInsets.top) ?? 0
        if Device.isPad {
            if s.width < 600 { return min(s.width * 1.58, s.height * 0.72) + safeTop }
            // 1042 骨架跟 PadHero 公式（竖宽×4/3、横宽×9/16），原 1003
            // 限高骨架≈391/420、真 hero 1112/672，加载完整页大跳。
            return padHeroHeight1042(width: s.width, portrait: orient1042.portrait)
        }
        return s.width > s.height ? s.height * 0.94 : min(s.width, s.height) * 1.58
    }
    private var safeTop1023: CGFloat {
        (UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }.first?.keyWindow?.safeAreaInsets.top) ?? 0
    }
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 26) {
                RoundedRectangle(cornerRadius: 0).fill(HomeStyle.card)
                    .frame(height: heroH1023)
                    .padding(.top, -safeTop1023)
                ForEach(0..<2, id: \.self) { r in
                    VStack(alignment: .leading, spacing: 10) {
                        RoundedRectangle(cornerRadius: 6).fill(HomeStyle.card).frame(width: 90, height: 18)
                        HStack(spacing: 12) {
                            // 1.23.68 跟真实首页一样：第一排「继续观看」横图，第二排海报
                            ForEach(0..<(r == 0 ? 2 : 4), id: \.self) { _ in
                                RoundedRectangle(cornerRadius: 10).fill(HomeStyle.card)
                                    .frame(width: r == 0 ? 240 : 110, height: r == 0 ? 135 : 165)
                            }
                        }
                    }
                    .padding(.horizontal, 16)
                }
            }
        }
        .scrollDisabled(true)
        .ignoresSafeArea(edges: .top)
        .opacity(dim ? 0.55 : 1)
        .onAppear { withAnimation(.easeInOut(duration: 0.8).repeatForever(autoreverses: true)) { dim = true } }
        .allowsHitTesting(false)
    }
}

/// 1.23.134：每次启动 App 换一个种子；同一次运行里顺序固定（不因刷新乱跳），下次打开就不一样
enum LaunchShuffle {
    static let seed = UInt64.random(in: 1...UInt64.max)
    struct RNG: RandomNumberGenerator {
        var s: UInt64
        mutating func next() -> UInt64 { s &+= 0x9E3779B97F4A7C15; var z = s
            z = (z ^ (z >> 30)) &* 0xBF58476D1CE4E5B9; z = (z ^ (z >> 27)) &* 0x94D049BB133111EB; return z ^ (z >> 31) }
    }
    static func shuffled<T>(_ xs: [T], salt: UInt64) -> [T] { var g = RNG(s: seed ^ salt); return xs.shuffled(using: &g) }
}
