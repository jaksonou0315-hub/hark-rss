import AVFoundation
import SwiftUI
import UIKit
import Combine
import VLCKitSPM

/// 1.23.113 MV 缩略图：898 改中间帧优先（50%→35%→65%→20%→80%），全黑不缓存，存到 Caches/mvthumbs/<hash>.jpg。
/// AVFoundation 能开的用 AVAssetImageGenerator，其余（mkv/avi/flv…）用 VLC 截图。同时最多 2 个在跑。
@MainActor
final class MVThumbs {
    static let shared = MVThumbs()
    private let mem = NSCache<NSString, UIImage>()
    // 935 同一 MV 多格共用抽帧任务并引用计数：最后一个等待者取消（滑走）才取消任务，
    // 排队中的直接出队不占槽；原取消不传播，滑走的格子照样逐个抽堵住可见格
    private struct Running935 { var task: Task<UIImage?, Never>; var refs: Int }
    private var running: [String: Running935] = [:]
    private var fallbackIndex935: [String: [(artist: String, cover: String)]]?
    private var fallbackGen935 = 0
    private var fallbackCancellable935: AnyCancellable?
    private init() {
        fallbackCancellable935 = MusicStore.shared.$tracks.sink { [weak self] _ in
            MainActor.assumeIsolated { self?.fallbackIndex935 = nil; self?.fallbackGen935 += 1 }
        }
    }
    private var slots = 0
    private var waiters: [(id: UUID, at941: Date, cont: CheckedContinuation<Bool, Never>)] = []   // 926 带 id 可超时摘除；941 带入队时刻做老化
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
    /// 973 缩略图缓存键带文件指纹（大小+修改时间+哈希）：同 id 文件换了内容
    /// 旧图不再永久顶着；指纹变了自然重抽。旧版只有 id 的缓存文件成孤儿，
    /// 存储页清 MV 缩略图时一并清（同 922 换目录作废先例）。
    static func key973(_ t: MusicTrack) -> String {
        t.id + "|" + String(t.file.size) + "|" + (t.file.meta["mtime"] ?? "") + "|" + (t.file.meta["hash"] ?? "")
    }
    /// 973 删 MV 时清它的缩略图+负缓存+暗帧接受标记（原删 MV 不清，旧图占地且同 id 加回顶旧图）
    static func clear973(_ t: MusicTrack) {
        let k = key973(t)
        shared.mem.removeObject(forKey: k as NSString)
        shared.acceptedDark973.remove(k)
        for u in [file(k), failFile904(k), darkMark973(k)] { try? FileManager.default.removeItem(at: u) }
    }
    /// 973 MV 改名/移动：缩略图文件跟着换键，不重抽（内容没变，指纹只差 id 段）
    static func remap973(from o: MusicTrack, to n: MusicTrack) {
        let ko = key973(o), kn = key973(n)
        guard ko != kn else { return }
        if let img = shared.mem.object(forKey: ko as NSString) {
            shared.mem.setObject(img, forKey: kn as NSString)
            shared.mem.removeObject(forKey: ko as NSString)
        }
        if shared.acceptedDark973.remove(ko) != nil { shared.acceptedDark973.insert(kn) }
        let fm = FileManager.default
        for (a, b) in [(file(ko), file(kn)), (failFile904(ko), failFile904(kn)), (darkMark973(ko), darkMark973(kn))] {
            if fm.fileExists(atPath: a.path), !fm.fileExists(atPath: b.path) { try? fm.moveItem(at: a, to: b) }
        }
    }
    /// 973 已接受的暗帧标记文件：读缓存时不把接受过的暗帧当黑图删掉重抽
    private static func darkMark973(_ id: String) -> URL { file(id).appendingPathExtension("dark973") }
    private var acceptedDark973: Set<String> = []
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
        shared.acceptedDark973 = []   // 973
    }

    /// 935 只查内存（同步、主线程安全）：原 cached() 主线程读盘+解码+验黑，每格出现都卡一帧
    func cached(_ id: String) -> UIImage? {
        // 898 旧版把全黑帧当成功缓存，读到黑图删掉重抽，不再永久纯黑
        // 973 反复抽不到亮帧后接受的暗帧（acceptedDark973）不淘汰，不然接受了也留不住
        if let i = mem.object(forKey: id as NSString) {
            if let cg = i.cgImage, Self.isDark(cg), !acceptedDark973.contains(id) {
                mem.removeObject(forKey: id as NSString)
            } else { return i }
        }
        return nil
    }
    /// 935 磁盘缓存后台读+解码+验黑，命中回填内存
    func cachedDisk935(_ id: String) async -> UIImage? {
        if let i = cached(id) { return i }
        let url935 = Self.file(id)
        let mark973 = Self.darkMark973(id)
        let img935 = await Task.detached(priority: .utility) { () -> (UIImage, Bool)? in
            guard let d = try? Data(contentsOf: url935), let i = UIImage(data: d) else { return nil }
            let accepted973 = FileManager.default.fileExists(atPath: mark973.path)
            if let cg = i.cgImage, MVThumbs.isDark(cg), !accepted973 {
                try? FileManager.default.removeItem(at: url935); return nil
            }
            return (i, accepted973)
        }.value
        if let img935 {
            mem.setObject(img935.0, forKey: id as NSString)
            if img935.1 { acceptedDark973.insert(id) }
            return img935.0
        }
        return nil
    }

    /// 904 负缓存：暗场/抽不到帧 24 小时内不反复重抽（原每次进页全位置重抽两轮）
    private static func failFile904(_ id: String) -> URL { file(id).appendingPathExtension("fail904") }

    func thumb(_ t: MusicTrack) async -> UIImage? {
        let key973 = Self.key973(t)   // 973 缓存键带文件指纹，内容换了不顶旧图
        if let i = cached(key973) { return i }
        if let r = running[key973] {
            running[key973]?.refs += 1
            return await awaitRunning935(key973, task: r.task)
        }
        // 935 磁盘命中/负缓存检查放后台（原主线程读图+stat）
        if let i = await cachedDisk935(key973) { return i }
        // 973 负缓存记失败次数并指数拉长重试间隔（6h→12h→24h…封顶 7 天）：
        // 暗场 MV 原每 6 小时双引擎整轮重抽重烧，现在越失败等越久；
        // 失败满 2 次后第三轮若最亮的暗帧不算纯黑就接受它（见下面），不再无限重抽。
        let failURL935 = Self.failFile904(key973)
        let failState973 = await Task.detached(priority: .utility) { () -> (count: Int, wait: Bool) in
            guard let d = try? failURL935.resourceValues(forKeys: [.contentModificationDateKey]).contentModificationDate
            else { return (0, false) }
            let count973 = (try? Data(contentsOf: failURL935))
                .flatMap { Int(String(decoding: $0, as: UTF8.self)) } ?? 1   // 旧版空文件算失败 1 次
            let backoff973 = min(6.0 * 3600 * pow(2.0, Double(max(0, count973 - 1))), 7 * 24 * 3600)
            return (count973, Date().timeIntervalSince(d) < backoff973)
        }.value
        if failState973.wait { return nil }
        if Task.isCancelled { return nil }
        if let r = running[key973] {   // 等磁盘检查期间别人已开抽
            running[key973]?.refs += 1
            return await awaitRunning935(key973, task: r.task)
        }
        let priorFails973 = failState973.count
        let task = Task<UIImage?, Never> { @MainActor [self] in
            guard await acquire() else { return nil }   // 926 排队超时/取消不占槽、不堵后面整页
            defer { release() }
            guard !Task.isCancelled, let src = SourceStore.shared.source(t.sourceId) else { return nil }
            let p = SourceStore.shared.provider(for: src)
            // 898 网盘直链会过期/抽帧偶发失败：整链重试一次，每次重新取 playable；
            // AV 全黑/开不了（HEVC 容器等）落 VLC，黑帧不写缓存
            var img: UIImage?
            var darkBest973: UIImage?   // 973 本轮最亮的暗帧（接受暗帧时用）
            func noteDark973(_ cand: UIImage?) {
                guard let cand, let cg = cand.cgImage else { return }
                if let cur = darkBest973?.cgImage, Self.brightness973(cur) >= Self.brightness973(cg) { return }
                darkBest973 = cand
            }
            for attempt898 in 0..<2 {
                if Task.isCancelled { break }
                if attempt898 > 0 { try? await Task.sleep(nanoseconds: 800_000_000) }
                // 926 playable/avFrame 原无超时，网盘直链挂起占槽永久、两个堵死整页；各加竞速超时
                guard let m = await Self.withTimeout926(15, { try? await p.playable(t.file) }) ?? nil else { continue }
                if Task.isCancelled { break }
                if Self.avExts.contains(t.file.ext.lowercased()) {
                    let r973 = await Self.withTimeout926(15, { await Self.avFrame(m) }) ?? nil
                    if let a = r973?.bright { img = a } else {
                        noteDark973(r973?.dark)
                        let v973 = await VLCSnap.grab(m)
                        img = v973.bright; noteDark973(v973.dark)
                    }
                } else {
                    let v973 = await VLCSnap.grab(m)
                    img = v973.bright; noteDark973(v973.dark)
                }
                if let img, let cg = img.cgImage, !Self.isDark(cg) { break }
                noteDark973(img)
                img = nil
            }
            // 973 已失败满 2 次、这一轮还是只有暗帧：最亮暗帧平均亮度 ≥12（不是纯黑）
            // 就接受它当缩略图并打标记，暗场 MV 不再每轮双引擎重抽；纯黑仍不接受。
            var acceptedDarkNow973 = false
            if img == nil, priorFails973 >= 2, let dark973 = darkBest973,
               let cg = dark973.cgImage, Self.brightness973(cg) >= 12 {
                img = dark973
                acceptedDarkNow973 = true
            }
            if let img {
                mem.setObject(img, forKey: key973 as NSString)
                if acceptedDarkNow973 { acceptedDark973.insert(key973) }
                // 935 JPEG 编码+写盘后台（原主线程编码写盘）
                let file935 = Self.file(key973), fail935 = Self.failFile904(key973)
                let mark973 = Self.darkMark973(key973)
                Task.detached(priority: .utility) {
                    if let d = img.jpegData(compressionQuality: 0.8) {
                        try? d.write(to: file935)
                        try? FileManager.default.removeItem(at: fail935)
                        if acceptedDarkNow973 { try? Data().write(to: mark973) }
                    }
                }
            } else if !Task.isCancelled {
                // 935 取消（滑走）不写负缓存，不毒化重试间隔；真失败记次数+1（973）
                let fail935 = Self.failFile904(key973)
                let next973 = priorFails973 + 1
                Task.detached(priority: .utility) { try? String(next973).data(using: .utf8)?.write(to: fail935) }
            }
            return img
        }
        running[key973] = Running935(task: task, refs: 1)
        return await awaitRunning935(key973, task: task)
    }

    /// 935 等共用任务：本格取消时引用计数减一，归零取消任务（排队出队/抽帧中止）；
    /// 还有别格在等则任务继续，本格等结果（同图可见格受益）
    private func awaitRunning935(_ id: String, task: Task<UIImage?, Never>) async -> UIImage? {
        final class Box935 { var settled = false }
        let box935 = Box935()
        let r = await withTaskCancellationHandler {
            await task.value
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, !box935.settled else { return }
                box935.settled = true
                self.releaseRef935(id)
            }
        }
        if !box935.settled {
            box935.settled = true
            releaseRef935(id)
        }
        return r
    }
    private func releaseRef935(_ id: String) {
        guard var r = running[id] else { return }
        r.refs -= 1
        if r.refs <= 0 {
            running[id] = nil
            r.task.cancel()   // 已完成任务 cancel 无副作用；排队/抽帧中则中止
        } else {
            running[id] = r
        }
    }

    /// 935 兜底封面索引：归一歌名 → [(归一歌手, 封面)]，后台建、曲库变更失效。
    /// 原每格失败后主线程全库 filter+逐首 norm904，整页失败格 O(格子×全库)。
    func fallbackCover935(title: String, artist: String) async -> String? {
        for _935 in 0..<2 where fallbackIndex935 == nil {   // 建索引期间曲库变了重建一次
            let gen935 = fallbackGen935
            let tracks935 = MusicStore.shared.musicTracks
            let idx935 = await Task.detached(priority: .utility) { () -> [String: [(artist: String, cover: String)]] in
                var idx: [String: [(artist: String, cover: String)]] = [:]
                for t in tracks935 {
                    guard let c = t.cover else { continue }
                    idx[MVThumbView.norm904(t.title), default: []].append((MVThumbView.norm904(t.artist), c))
                }
                return idx
            }.value
            if gen935 == fallbackGen935 { fallbackIndex935 = idx935 }
        }
        let cands935 = fallbackIndex935?[title] ?? []
        if let hit935 = cands935.first(where: { MVThumbView.artistMatch904($0.artist, artist) }) { return hit935.cover }
        if cands935.count == 1 { return cands935[0].cover }   // 歌名唯一不怕错歌手
        return nil
    }

    private func acquire() async -> Bool {
        if Task.isCancelled { return false }
        if slots < 2 { slots += 1; return true }
        let id = UUID()
        // 926 排队 90 秒超时摘除等待者返回 false，不无限排队逐个抽滑走的格子
        DispatchQueue.main.asyncAfter(deadline: .now() + 90) { [weak self] in
            guard let self, let i = self.waiters.firstIndex(where: { $0.id == id }) else { return }
            self.waiters.remove(at: i).cont.resume(returning: false)
        }
        // 935 任务取消（格子滑走且无人共用）立即出队，不等超时、不占槽
        return await withTaskCancellationHandler {
            await withCheckedContinuation { waiters.append((id, Date(), $0)) }
        } onCancel: {
            Task { @MainActor [weak self] in
                guard let self, let i = self.waiters.firstIndex(where: { $0.id == id }) else { return }
                self.waiters.remove(at: i).cont.resume(returning: false)
            }
        }
    }
    private func release() {
        // 935 可见优先：最后排队的（刚滑到的可见格）先抽；早排队的滑走格靠取消/超时出队，
        // 原 FIFO 让滑走格排在可见格前面逐个抽，整页占位。
        // 941 老化防 LIFO 饥饿：持续滑动时新格不断插队，早排队且仍在等
        // （没滑走取消）的格子会被无限饿死到 90 秒超时。等满 10 秒的
        // 最老者优先于可见优先，拿到槽后其余仍按 LIFO。
        guard !waiters.isEmpty else { slots -= 1; return }
        if let aged941 = waiters.firstIndex(where: { Date().timeIntervalSince($0.at941) > 10 }) {
            waiters.remove(at: aged941).cont.resume(returning: true)
        } else {
            waiters.removeLast().cont.resume(returning: true)
        }
    }
    /// 926 超时竞速：先完成者胜，超时返回 nil（底层任务不强制取消，但不再占抽帧槽）
    private static func withTimeout926<T>(_ seconds: Double, _ work: @escaping @MainActor () async -> T?) async -> T? {
        await withCheckedContinuation { (c: CheckedContinuation<T?, Never>) in
            var done = false
            let workTask935 = Task { @MainActor in
                let r = await work()
                if !done { done = true; c.resume(returning: r) }
            }
            DispatchQueue.main.asyncAfter(deadline: .now() + seconds) {
                // 935 超时同时取消底层任务（原只竞速返回，playable/avFrame 继续跑占资源）
                if !done { done = true; workTask935.cancel(); c.resume(returning: nil) }
            }
        }
    }

    /// 973 返回亮帧与本轮最亮的暗帧（暗场 MV 接受暗帧时用）；都抽不到为 (nil, nil)
    private static func avFrame(_ m: PlayableMedia) async -> (bright: UIImage?, dark: UIImage?) {
        var opts: [String: Any] = [:]
        if !m.headers.isEmpty { opts["AVURLAssetHTTPHeaderFieldsKey"] = m.headers }
        let asset = AVURLAsset(url: m.url, options: opts)
        guard let dur = try? await asset.load(.duration), dur.seconds.isFinite, dur.seconds > 1 else { return (nil, nil) }
        let gen = AVAssetImageGenerator(asset: asset)
        gen.appliesPreferredTrackTransform = true
        gen.maximumSize = CGSize(width: 640, height: 640)
        gen.requestedTimeToleranceBefore = CMTime(seconds: 2, preferredTimescale: 600)
        gen.requestedTimeToleranceAfter = CMTime(seconds: 2, preferredTimescale: 600)
        // 898 中间帧优先，片头黑场/淡入不抢；全黑交 VLC，不缓存黑图
        var darkBest973: UIImage?
        for f in [0.5, 0.35, 0.65, 0.2, 0.8] {
            guard let cg = try? await gen.image(at: CMTime(seconds: dur.seconds * f, preferredTimescale: 600)).image else { continue }
            if !isDark(cg) { return (UIImage(cgImage: cg), darkBest973) }
            if darkBest973 == nil || brightness973(cg) > brightness973(darkBest973!.cgImage!) {
                darkBest973 = UIImage(cgImage: cg)
            }
        }
        return (nil, darkBest973)
    }

    /// 973 平均亮度（0–255）；判黑阈值不变（<28），接受暗帧时用它挑最亮的
    nonisolated static func brightness973(_ cg: CGImage) -> Int {
        let w = 16, h = 9
        var px = [UInt8](repeating: 0, count: w * h * 4)
        guard let ctx = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w * 4,
                                  space: CGColorSpaceCreateDeviceRGB(), bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return 255 }   // 973 测不了亮度按亮处理，不误杀
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
        var sum = 0
        for i in stride(from: 0, to: px.count, by: 4) { sum += (Int(px[i]) * 3 + Int(px[i + 1]) * 6 + Int(px[i + 2])) / 10 }
        return sum / (w * h)
    }
    /// 平均亮度很低就算太暗（阈值同原 isDark，不放宽）
    nonisolated static func isDark(_ cg: CGImage) -> Bool { brightness973(cg) < 28 }
}

/// VLC 截图（AVFoundation 开不了的格式）
@MainActor
final class VLCSnap: NSObject, VLCMediaThumbnailerDelegate {
    private var cont: CheckedContinuation<(bright: UIImage?, dark: UIImage?), Never>?
    private var thumbnailer: VLCMediaThumbnailer?
    private var tries = 0
    private var media: VLCMedia?
    private var darkBest973: UIImage?   // 973 本轮最亮的暗帧

    /// 973 返回亮帧与最亮暗帧（暗场 MV 接受暗帧时用）
    static func grab(_ m: PlayableMedia) async -> (bright: UIImage?, dark: UIImage?) {
        let s = VLCSnap()
        return await s.run(m)
    }

    private func run(_ m: PlayableMedia) async -> (bright: UIImage?, dark: UIImage?) {   // 973 签名跟上 grab/cont 元组改造（漏改编译必挂）
        // 935 取消传播：格子滑走任务取消时立即 finish 释放槽（原只能等 30 秒超时）
        await withTaskCancellationHandler {
            await withCheckedContinuation { c in
                if Task.isCancelled { c.resume(returning: (nil, nil)); return }   // 935 已取消别等 30 秒
                cont = c
                let md = VLCMedia(url: m.url)
                for o in m.vlcOptions { md.addOption(o) }
                media = md
                fetch(0.5)
                DispatchQueue.main.asyncAfter(deadline: .now() + 30) { [weak self] in self?.finish973(nil) }   // 922 60→30s，抽不到别占槽位堵后面整页；926 闭包原被注释吞掉编译必挂
            }
        } onCancel: {
            Task { @MainActor [weak self] in self?.finish973(nil) }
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
        Task { @MainActor in self.finish973(nil) }
    }

    nonisolated func mediaThumbnailer(_ mediaThumbnailer: VLCMediaThumbnailer, didFinishThumbnail thumbnail: CGImage) {
        let dark = MVThumbs.isDark(thumbnail)
        let img = UIImage(cgImage: thumbnail)
        Task { @MainActor in
            if dark {
                // 973 记下最亮的暗帧，接受暗帧时用
                if self.darkBest973 == nil
                    || MVThumbs.brightness973(thumbnail) > MVThumbs.brightness973(self.darkBest973!.cgImage!) {
                    self.darkBest973 = img
                }
                // 898 中间帧优先逐个换位，全黑不缓存黑图
                let positions898: [Float] = [0.35, 0.65, 0.2, 0.8]
                if self.tries < positions898.count {
                    let pos = positions898[self.tries]
                    self.tries += 1
                    self.fetch(pos)
                } else {
                    self.finish973(nil)
                }
            } else {
                self.finish973(img)
            }
        }
    }

    private func finish973(_ img: UIImage?) {
        guard let c = cont else { return }
        cont = nil
        thumbnailer = nil
        media = nil
        c.resume(returning: (img, darkBest973))
    }
}

/// MV 卡片画面：同名图片 → 缓存截图 → 后台截图 → 占位
struct MVThumbView: View {
    var mv: MusicTrack
    /// 640 MV 页没封面占位 .mv-thumb.empty：平的白8%深底 + 小播放图标白35%，不用渐变/玻璃；其他入口原样
    var flat640 = false
    @State private var img: UIImage?
    @State private var imgKey973: String = ""   // 973 当前图属于哪支 MV，格子复用换支先清旧图/兜底态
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
        .task(id: MVThumbs.key973(mv)) {   // 973 文件换内容（指纹变）重取缩略图，不顶旧图
            let k973 = MVThumbs.key973(mv)
            if imgKey973 != k973 { imgKey973 = k973; img = nil; fallbackCover898 = nil; extractFailed922 = false }
            if let c = MVThumbs.shared.cached(k973) { img = c; return }
            // 935 磁盘缓存后台读（原主线程读盘解码），命中直接显示不等防滑延迟
            if let c = await MVThumbs.shared.cachedDisk935(k973) {
                if !Task.isCancelled { img = c }
                return
            }
            try? await Task.sleep(nanoseconds: 250_000_000)   // 快速滑过的格子不截
            if Task.isCancelled { return }
            img = await MVThumbs.shared.thumb(mv)
            if img == nil, !Task.isCancelled {
                // 922 真抽不到才兜底：同名图优先，其次同歌手同歌名歌曲封面（每首不同）
                if fallbackCover898 == nil, mv.cover == nil { fallbackCover898 = await Self.albumCover898(mv) }   // 935 索引后台建，不全库扫描堵主线程
                extractFailed922 = true
            }
        }
    }

    /// 898 兜底封面 + 904 匹配放宽：归一后同歌手同歌名 → 歌名唯一 → 同歌手专辑。
    /// 归一去括号标注（Official MV/4K 等）、feat.、标点空格；歌手取主唱段比对。
    @MainActor private static func albumCover898(_ mv: MusicTrack) async -> String? {
        let title = norm904(mv.title), artist = norm904(mv.artist)
        guard !title.isEmpty else { return nil }
        // 935 走 MVThumbs 兜底索引（同歌手同歌名 → 歌名唯一，口径同原全库扫描）
        // 922 删「同歌手第一张专辑」兜底：整页 MV 全铺同一张图就是它；
        // 抽不到又无同歌封面就留占位，不拿别人的图冒充画面
        return await MVThumbs.shared.fallbackCover935(title: title, artist: artist)
    }

    nonisolated static func norm904(_ s: String) -> String {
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

    nonisolated static func artistMatch904(_ a: String, _ b: String) -> Bool {
        guard !a.isEmpty, !b.isEmpty else { return false }
        if a == b { return true }
        // 主唱段：归一已去标点，合作歌手拼接时一方为另一方前缀且足够长
        let (short, long) = a.count < b.count ? (a, b) : (b, a)
        return short.count >= 2 && long.hasPrefix(short)
    }
}

/// 973 MV 时长探针：mkv/avi/flv 等读不了标签的格式用 VLC 解析取时长（不播放），
/// 给 MV 时长牌用。模式同 MediaInfo 的 VLCProbe，超时 12 秒放弃（下次文件变了再探）。
@MainActor
final class MVProbe973: NSObject, VLCMediaDelegate {
    private var cont: CheckedContinuation<Double?, Never>?
    private var media: VLCMedia?

    static func duration(_ p: PlayableMedia) async -> Double? {
        let probe = MVProbe973()
        return await probe.run(p)
    }
    private func run(_ p: PlayableMedia) async -> Double? {
        await withCheckedContinuation { c in
            cont = c
            let m = VLCMedia(url: p.url)
            for o in p.vlcOptions { m.addOption(o) }
            m.delegate = self
            media = m
            m.parse(options: [.parseNetwork, .fetchNetwork], timeout: 12_000)
            DispatchQueue.main.asyncAfter(deadline: .now() + 14) { [weak self] in self?.finish973() }
        }
    }
    nonisolated func mediaDidFinishParsing(_ aMedia: VLCMedia) {
        Task { @MainActor in self.finish973() }
    }
    private func finish973() {
        guard let c = cont else { return }
        cont = nil
        let ms = media?.length.intValue ?? 0
        media?.delegate = nil
        media = nil
        c.resume(returning: ms > 0 ? Double(ms) / 1000 : nil)
    }
}
