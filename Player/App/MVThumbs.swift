import AVFoundation
import SwiftUI
import UIKit
import VLCKitSPM

/// 1.23.113 MV 缩略图：898 改中间帧优先（50%→35%→65%→20%→80%），全黑不缓存，存到 Caches/mvthumbs/<hash>.jpg。
/// AVFoundation 能开的用 AVAssetImageGenerator，其余（mkv/avi/flv…）用 VLC 截图。同时最多 2 个在跑。
@MainActor
final class MVThumbs {
    static let shared = MVThumbs()
    private let mem = NSCache<NSString, UIImage>()
    private var running: [String: Task<UIImage?, Never>] = [:]
    private var slots = 0
    private var waiters: [(id: UUID, cont: CheckedContinuation<Bool, Never>)] = []   // 926 等待者带 id 可超时摘除
    private static let avExts: Set<String> = ["mp4", "m4v", "mov", "3gp"]

    static var dir: URL {
        // 922 换目录失效旧缓存：旧版兜底封面铺满整页（同歌手第一张专辑），
        // 旧抽帧/负缓存一并作废，每个 MV 按自己文件重抽；键仍是文件 id（源+文件）不撞
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("mvthumbs922", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }
    private static func file(_ id: String) -> URL {
        let h = id.unicodeScalars.reduce(UInt64(1469598103934665603)) { ($0 ^ UInt64($1.value)) &* 1099511628211 }
        return dir.appendingPathComponent(String(h, radix: 16) + ".jpg")
    }
    /// 存储与缓存页用
    static var diskBytes: Int64 {
        let fm = FileManager.default
        return ((try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? [])
            .reduce(Int64(0)) { $0 + Int64((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }
    static func clear() {
        try? FileManager.default.removeItem(at: dir)
        // 922 旧目录一并清，存储页清缓存不留旧图占地
        let old922 = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("mvthumbs", isDirectory: true)
        try? FileManager.default.removeItem(at: old922)
        shared.mem.removeAllObjects()
    }

    func cached(_ id: String) -> UIImage? {
        // 898 旧版把全黑帧当成功缓存，读到黑图删掉重抽，不再永久纯黑
        if let i = mem.object(forKey: id as NSString) {
            if let cg = i.cgImage, Self.isDark(cg) { mem.removeObject(forKey: id as NSString) } else { return i }
        }
        if let d = try? Data(contentsOf: Self.file(id)), let i = UIImage(data: d) {
            if let cg = i.cgImage, Self.isDark(cg) { try? FileManager.default.removeItem(at: Self.file(id)); return nil }
            mem.setObject(i, forKey: id as NSString); return i
        }
        return nil
    }

    /// 904 负缓存：暗场/抽不到帧 24 小时内不反复重抽（原每次进页全位置重抽两轮）
    private static func failFile904(_ id: String) -> URL { file(id).appendingPathExtension("fail904") }
    private static func recentlyFailed904(_ id: String) -> Bool {
        guard let d = try? failFile904(id).resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
        else { return false }
        return Date().timeIntervalSince(d) < 6 * 3600   // 922 负缓存24h→6h，临时网络失败不整天占位
    }

    func thumb(_ t: MusicTrack) async -> UIImage? {
        if let i = cached(t.id) { return i }
        if Self.recentlyFailed904(t.id) { return nil }
        if let r = running[t.id] { return await r.value }
        let task = Task<UIImage?, Never> { @MainActor [self] in
            guard await acquire() else { return nil }   // 926 排队超时不占槽、不堵后面整页
            defer { release() }
            guard let src = SourceStore.shared.source(t.sourceId) else { return nil }
            let p = SourceStore.shared.provider(for: src)
            // 898 网盘直链会过期/抽帧偶发失败：整链重试一次，每次重新取 playable；
            // AV 全黑/开不了（HEVC 容器等）落 VLC，黑帧不写缓存
            var img: UIImage?
            for attempt898 in 0..<2 {
                if attempt898 > 0 { try? await Task.sleep(nanoseconds: 800_000_000) }
                // 926 playable/avFrame 原无超时，网盘直链挂起占槽永久、两个堵死整页；各加竞速超时
                guard let m = await Self.withTimeout926(15, { try? await p.playable(t.file) }) ?? nil else { continue }
                if Self.avExts.contains(t.file.ext.lowercased()) {
                    if let a = await Self.withTimeout926(15, { await Self.avFrame(m) }) ?? nil { img = a } else { img = await VLCSnap.grab(m) }
                } else {
                    img = await VLCSnap.grab(m)
                }
                if let img, let cg = img.cgImage, !Self.isDark(cg) { break }
                img = nil
            }
            if let img, let d = img.jpegData(compressionQuality: 0.8) {
                try? d.write(to: Self.file(t.id))
                try? FileManager.default.removeItem(at: Self.failFile904(t.id))
                mem.setObject(img, forKey: t.id as NSString)
            } else {
                try? Data().write(to: Self.failFile904(t.id))   // 904 记负缓存，24h 后再试
            }
            return img
        }
        running[t.id] = task
        let r = await task.value
        running[t.id] = nil
        return r
    }

    private func acquire() async -> Bool {
        if slots < 2 { slots += 1; return true }
        let id = UUID()
        // 926 排队 90 秒超时摘除等待者返回 false，不无限排队逐个抽滑走的格子
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
            guard let self, let i = self.waiters.firstIndex(where: { $0.id == id }) else { return }
            self.waiters.remove(at: i).cont.resume(returning: false)
        }
        return await withCheckedContinuation { waiters.append((id, $0)) }
    }
    private func release() {
        if !waiters.isEmpty { waiters.removeFirst().cont.resume(returning: true) } else { slots -= 1 }
    }
    /// 926 超时竞速：先完成者胜，超时返回 nil（底层任务不强制取消，但不再占抽帧槽）
    private static func withTimeout926<T>(_ seconds: Double, _ work: @escaping @MainActor () async -> T?) async -> T? {
        await withCheckedContinuation { (c: CheckedContinuation<T?, Never>) in
            var done = false
            Task { @MainActor in
                let r = await work()
                if !done { done = true; c.resume(returning: r) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
                if !done { done = true; c.resume(returning: nil) }
            }
        }
    }

    private static func avFrame(_ m: PlayableMedia) async -> UIImage? {
        var opts: [String: Any] = [:]
        if !m.headers.isEmpty { opts["AVURLAssetHTTPHeaderFieldsKey"] = m.headers }
        let asset = AVURLAsset(url: m.url, options: opts)
        guard let dur = try? await asset.load(.duration), dur.seconds.isFinite, dur.seconds > 1 else { return nil }
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 640, height: 640)
        gen.requestedTimeToleranceBefore = CMTime(seconds: 2, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = CMTime(seconds: 2, preferredTimescale: 600)
        // 898 中间帧优先，片头黑场/淡入不抢；全黑返回 nil 交 VLC，不缓存黑图
        for f in [0.5, 0.35, 0.65, 0.2, 0.8] {
            guard let cg = try? await gen.image(at: CMTime(seconds: dur.seconds * f, preferredTimescale: 600)).image else { continue }
            if !isDark(cg) { return UIImage(cgImage: cg) }
        }
        return nil
    }

    /// 平均亮度很低就算太暗
    nonisolated static func isDark(_ cg: CGImage) -> Bool {
        let w = 16, h = 9
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return false }
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var sum = 0
        for i in stride(from: 0, to: px.count, by: 4) { sum += (Int(px[i]) * 3 + Int(px[i + 1]) * 6 + Int(px[i + 2])) / 10 }
        return sum / (w * h) < 28
    }
}

/// VLC 截图（AVFoundation 开不了的格式）
@MainActor
final class VLCSnap: NSObject, VLCMediaThumbnailerDelegate {
    private var cont: CheckedContinuation<UIImage?, Never>?
    private var thumbnailer: VLCMediaThumbnailer?
    private var tries = 0
    private var media: VLCMedia?

    static func grab(_ m: PlayableMedia) async -> UIImage? {
        let s = VLCSnap()
        return await s.run(m)
    }

    private func run(_ m: PlayableMedia) async -> UIImage? {
        await withCheckedContinuation { c in
            cont = c
            let md = VLCMedia(url: m.url)
            for o in m.vlcOptions { md.addOption(o) }
            media = md
            fetch(0.5)
            DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.finish(nil) }   // 922 60→30s，抽不到别占槽位堵后面整页；926 闭包原被注释吞掉编译必挂
        }
    }

    private func fetch(_ pos: Float) {
        guard let md = media else { return }
        let t = VLCMediaThumbnailer(media: md, andDelegate: self)
        t.snapshotPosition = pos
        t.thumbnailWidth = 640
        t.thumbnailHeight = 360
        thumbnailer = t
        t.fetchThumbnail()
    }

    nonisolated func mediaThumbnailerDidTimeOut(_ mediaThumbnailer: VLCMediaThumbnailer) {
        Task { @MainActor in self.finish(nil) }
    }

    nonisolated func mediaThumbnailer(_ mediaThumbnailer: VLCMediaThumbnailer, didFinishThumbnail thumbnail: CGImage) {
        let dark = MVThumbs.isDark(thumbnail)
        let img = UIImage(cgImage: thumbnail)
        Task { @MainActor in
            if dark {
                // 898 中间帧优先逐个换位，全黑 finish(nil) 不缓存
                let positions898: [Float] = [0.35, 0.65, 0.2, 0.8]
                if self.tries < positions898.count {
                    let pos = positions898[self.tries]
                    self.tries += 1
                    self.fetch(pos)
                } else {
                    self.finish(nil)
                }
            } else {
                self.finish(img)
            }
        }
    }

    private func finish(_ img: UIImage?) {
        guard let c = cont else { return }
        cont = nil
        thumbnailer = nil
        media = nil
        c.resume(returning: img)
    }
}

/// MV 卡片画面：同名图片 → 缓存截图 → 后台截图 → 占位
struct MVThumbView: View {
    var mv: MusicTrack
    /// 640 MV 页没封面占位 .mv-thumb.empty：平的白8%深底 + 小播放图标白35%，不用渐变/玻璃；其他入口原样
    var flat640 = false
    @State private var img: UIImage?
    @State private var fallbackCover898: String?
    @State private var extractFailed922 = false   // 922 抽帧真失败后才许兜底封面

    var body: some View {
        ZStack {
            // 922 每个 MV 先用自己文件抽的帧；同名图/同歌封面只作抽不到时兜底。
            // 旧版 cover 优先+进页即铺同歌手第一张专辑封面，整页 MV 全是同一张图
            if let img {
                Image(uiImage: img).resizable().scaledToFill()
            } else if extractFailed922, let cover922 = mv.cover ?? fallbackCover898 {
                MusicCoverFill(cover: cover922)
            } else if flat640 {
                Color.white.opacity(0.08)
                Image(systemName: "play.fill").font(.system(size: 22)).foregroundStyle(.white.opacity(0.35))
            } else {
                LinearGradient(colors: [Color(white: 0.28), Color(white: 0.12)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note.tv").font(.system(size: 30)).foregroundStyle(.white.opacity(0.35))
            }
        }
        .task(id: mv.id) {
            if let c = MVThumbs.shared.cached(mv.id) { img = c; return }
            try? await Task.sleep(nanoseconds: 250_000_000)   // 快速滑过的格子不截
            if Task.isCancelled { return }
            img = await MVThumbs.shared.thumb(mv)
            if img == nil, !Task.isCancelled {
                // 922 真抽不到才兜底：同名图优先，其次同歌手同歌名歌曲封面（每首不同）
                if fallbackCover898 == nil, mv.cover == nil { fallbackCover898 = Self.albumCover898(mv) }   // 926 已有同名图不全库扫描兜底堵主线程
                extractFailed922 = true
            }
        }
    }

    /// 898 兜底封面 + 904 匹配放宽：归一后同歌手同歌名 → 歌名唯一 → 同歌手专辑。
    /// 归一去括号标注（Official MV/4K 等）、feat.、标点空格；歌手取主唱段比对。
    @MainActor private static func albumCover898(_ mv: MusicTrack) -> String? {
        let store = MusicStore.shared
        let title = norm904(mv.title), artist = norm904(mv.artist)
        guard !title.isEmpty else { return nil }
        let withCover = store.musicTracks.filter { $0.cover != nil && norm904($0.title) == title }
        if let t = withCover.first(where: { artistMatch904(norm904($0.artist), artist) }) { return t.cover }
        if withCover.count == 1 { return withCover[0].cover }   // 歌名唯一不怕错歌手
        // 922 删「同歌手第一张专辑」兜底：整页 MV 全铺同一张图就是它；
        // 抽不到又无同歌封面就留占位，不拿别人的图冒充画面
        return nil
    }

    private static func norm904(_ s: String) -> String {
        var v = s.lowercased()
        // 去括号标注段
        for (o, c) in [("(", ")"), ("[", "]"), ("（", "）"), ("【", "】")] {
            while let a = v.range(of: o), let b = v.range(of: c, range: a.upperBound..<v.endIndex) {
                v.removeSubrange(a.lowerBound..<b.upperBound)
            }
        }
        for tail in [" feat.", " feat ", " featuring ", " ft.", " - mv", " mv", " official", " lyrics", " 4k", " hd"] {
            if let r = v.range(of: tail) { v = String(v[..<r.lowerBound]) }
        }
        return String(v.unicodeScalars.filter { CharacterSet.alphanumerics.contains($0) })
    }

    private static func artistMatch904(_ a: String, _ b: String) -> Bool {
        guard !a.isEmpty, !b.isEmpty else { return false }
        if a == b { return true }
        // 主唱段：归一已去标点，合作歌手拼接时一方为另一方前缀且足够长
        let (short, long) = a.count < b.count ? (a, b) : (b, a)
        return short.count >= 2 && long.hasPrefix(short)
    }
}
