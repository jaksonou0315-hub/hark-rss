import SwiftUI
import UIKit
import ImageIO

// 1.23.269 音乐专辑页 / 歌手页那套转场与页面搬到阅读通道（阅 电子书 / 墨与纸 漫画）。只放界面小组件和纯函数，不碰任何库：
// - 封面格子用 BookZoom.swift 的 bookZoomSource（matchedTransitionSource，滚出可见范围换成找不到的 id → 返回走普通动画）登记，
//   详情页用 readingZoomDestination（.navigationTransition(.zoom) + MusicZoomGate 转场途中不接点击）放大进来、返回缩回。
//   Namespace 用环境值 detailZoomNS，由各通道自己的导航栈根部提供（阅：YUELibraryView；墨与纸：MYZRootView）。
// - 作者页的署名比较键 ReadingPeople：整体 + 括号外 + 括号里，各自 YUEZhFold.fold（简繁 / 全半角 / 大小写 / 标点空格折叠）；
//   拆署名由各通道自己做，数据各读各的库，不读写音乐 / 有声书的别名表。
// - 作者页顶部大图 ReadingHeroImage：后台 ImageIO 缩图解码（不在 body 里解码），内存缓存，拿到后淡入。

/// 详情页：从对应封面 zoom 进来；没有 Namespace 的栈照常普通推入
private struct ReadingZoomDestination: ViewModifier {
    @Environment(\.detailZoomNS) private var ns
    let src: String
    @ViewBuilder func body(content: Content) -> some View {
        if let ns {
            content.navigationTransition(.zoom(sourceID: src, in: ns))
                .modifier(MusicZoomGate())      // 放大途中不接内容点击（防连点再推一页），返回 / 侧滑照常
        } else {
            content
        }
    }
}

extension View {
    /// 阅读通道详情页（src 与封面格子 bookZoomSource 用的同一个串）
    func readingZoomDestination(_ src: String) -> some View {
        modifier(ReadingZoomDestination(src: src))
    }
}

// MARK: - 署名比较

enum ReadingPeople {
    /// 一个人名的比较键：整体 + 括号外 + 括号里（「张三（Zhang San）」→ 张三zhangsan / 张三 / zhangsan），各自折叠
    static func keys(_ name: String) -> Set<String> {
        var parts = [name]
        if let o = name.firstIndex(where: { $0 == "（" || $0 == "(" }),
           let c = name[o...].firstIndex(where: { $0 == "）" || $0 == ")" }) {
            parts.append(String(name[name.index(after: o)..<c]))
            parts.append(String(name[..<o]) + String(name[name.index(after: c)...]))
        }
        return Set(parts.map { YUEZhFold.fold($0) }.filter { !$0.isEmpty })
    }

    /// 汇集作品：某件作品署名里任一人名的键和这一页的人名键对得上就算。键先按库里的「括号别名」扩几轮
    /// （库里有「李四（Li Si）」时，点「Li Si」也能找到只署「李四」的书）；合署的几个人各算各的，不会被并成一个人。
    /// 返回命中的作品（保持原顺序）和这一页收进来的各种写法（第一个是点进来的那个名字）
    static func collect<T>(_ items: [T], people: (T) -> [String], for pageNames: [String]) -> (items: [T], names: [String]) {
        var want = pageNames.reduce(into: Set<String>()) { $0.formUnion(keys($1)) }
        guard !want.isEmpty else { return ([], pageNames) }
        let perItem: [[String]] = items.map { people($0) }
        let all: [Set<String>] = perItem.flatMap { $0 }.map { keys($0) }
        for _ in 0..<3 {
            var grew = false
            for k in all where !k.isDisjoint(with: want) && !k.isSubset(of: want) { want.formUnion(k); grew = true }
            if !grew { break }
        }
        var hits: [T] = []
        var names: [String] = []
        var seen = Set<String>()
        for n in pageNames where seen.insert(n.lowercased()).inserted { names.append(n) }
        for (i, item) in items.enumerated() {
            let matched = perItem[i].filter { !keys($0).isDisjoint(with: want) }
            guard !matched.isEmpty else { continue }
            hits.append(item)
            for n in matched where seen.insert(n.lowercased()).inserted { names.append(n) }
        }
        return (hits, names)
    }
}

// MARK: - 作者页顶部大图

enum ReadingHeroArt {
    nonisolated(unsafe) private static let cache: NSCache<NSString, UIImage> = {
        let c = NSCache<NSString, UIImage>(); c.countLimit = 12; c.totalCostLimit = 64 << 20; return c
    }()
    /// 缓存键：文件路径 + 版本号（1.23.270 墨与纸换封面时文件名不变、版本 +1，用版本区分）
    /// 940 再带文件大小+修改时间：同路径同版本但文件被换掉（重新刮削/覆盖）不串旧封面
    nonisolated static func key(_ u: URL, _ version: Int) -> String {
        let v = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey])
        return u.path + "#" + String(version) + "#\(v?.fileSize ?? 0)@\(Int(v?.contentModificationDate?.timeIntervalSince1970 ?? 0))"
    }
    nonisolated static func cached(_ u: URL, version: Int = 0) -> UIImage? { cache.object(forKey: key(u, version) as NSString) }

    /// 后台按长边 maxPixel 缩图解码（ImageIO，不整张解大图），结果进内存缓存
    nonisolated static func load(_ u: URL, version: Int = 0, maxPixel: Int = 1400) async -> UIImage? {
        if let c = cached(u, version: version) { return c }
        let img = await Task.detached(priority: .userInitiated) { () -> UIImage? in
            guard let src = CGImageSourceCreateWithURL(u as CFURL, [kCGImageSourceShouldCache: false] as CFDictionary) else { return nil }
            let opts: [CFString: Any] = [
                kCGImageSourceCreateThumbnailFromImageAlways: true,
                kCGImageSourceCreateThumbnailWithTransform: true,
                kCGImageSourceShouldCacheImmediately: true,
                kCGImageSourceThumbnailMaxPixelSize: maxPixel
            ]
            guard let cg = CGImageSourceCreateThumbnailAtIndex(src, 0, opts as CFDictionary) else { return nil }
            return UIImage(cgImage: cg)
        }.value
        if let img, !Task.isCancelled {
            let cost = img.cgImage.map { $0.width * $0.height * 4 } ?? (1 << 20)
            cache.setObject(img, forKey: key(u, version) as NSString, cost: cost)
        }
        return img
    }
}

/// 作者页顶部大图：先铺占位色，图在后台解好后 0.3 秒淡入；调用方给 frame + clipped
struct ReadingHeroImage: View {
    let url: URL?
    let placeholder: Color
    /// 同一路径的图换过（墨与纸 coverVersion）时传新版本号
    var version: Int = 0
    @State private var img: UIImage?
    @State private var loaded: String?

    var body: some View {
        let k = url.map { ReadingHeroArt.key($0, version) }
        let shown: UIImage? = (loaded != nil && loaded == k ? img : nil) ?? url.flatMap { ReadingHeroArt.cached($0, version: version) }
        placeholder
            .overlay {
                if let shown {
                    Image(uiImage: shown).resizable().scaledToFill().transition(.opacity)
                }
            }
            .task(id: k) {
                guard let url, let k, ReadingHeroArt.cached(url, version: version) == nil else { return }
                let i = await ReadingHeroArt.load(url, version: version)
                guard !Task.isCancelled, let i else { return }
                withAnimation(.easeOut(duration: 0.3)) { img = i; loaded = k }
            }
    }
}

/// 作者页顶栏中间的小标题：随滚动淡入（和页面大标题的缩小淡出重叠），只有它读滚动位置
struct ReadingPersonTitle: View {
    let scroll: ArtistHeaderScroll
    let name: String
    var color: Color = .primary
    var body: some View {
        let t = scroll.title
        Text(name).font(.headline).foregroundStyle(color).lineLimit(1)
            .opacity(Double(t))
            .offset(y: (1 - t) * 6)
            .frame(maxWidth: 240)
    }
}
