import AVFoundation
import SwiftUI
import UIKit
import VLCKitSPM

/// 1.23.113 MV 缩略图：从视频约 20% 处取一帧（太暗换 35%、50%），存到 Caches/mvthumbs/<hash>.jpg。
/// AVFoundation 能开的用 AVAssetImageGenerator，其余（mkv/avi/flv…）用 VLC 截图。同时最多 2 个在跑。
@MainActor
final class MVThumbs {
    static let shared = MVThumbs()
    private let mem = NSCache<NSString, UIImage>()
    private var running: [String: Task<UIImage?, Never>] = [:]
    private var slots = 0
    private var waiters: [CheckedContinuation<Void, Never>] = []
    private static let avExts: Set<String> = ["mp4", "m4v", "mov", "3gp"]

    static var dir: URL {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("mvthumbs", isDirectory: true)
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
        shared.mem.removeAllObjects()
    }

    func cached(_ id: String) -> UIImage? {
        if let i = mem.object(forKey: id as NSString) { return i }
        if let d = try? Data(contentsOf: Self.file(id)), let i = UIImage(data: d) { mem.setObject(i, forKey: id as NSString); return i }
        return nil
    }

    func thumb(_ t: MusicTrack) async -> UIImage? {
        if let i = cached(t.id) { return i }
        if let r = running[t.id] { return await r.value }
        let task = Task<UIImage?, Never> { @MainActor [self] in
            await acquire()
            defer { release() }
            guard let src = SourceStore.shared.source(t.sourceId) else { return nil }
            let p = SourceStore.shared.provider(for: src)
            guard let m = try? await p.playable(t.file) else { return nil }
            let img: UIImage?
            if Self.avExts.contains(t.file.ext.lowercased()) {
                if let a = await Self.avFrame(m) { img = a } else { img = await VLCSnap.grab(m) }
            } else {
                img = await VLCSnap.grab(m)
            }
            if let img, let d = img.jpegData(compressionQuality: 0.8) {
                try? d.write(to: Self.file(t.id))
                mem.setObject(img, forKey: t.id as NSString)
            }
            return img
        }
        running[t.id] = task
        let r = await task.value
        running[t.id] = nil
        return r
    }

    private func acquire() async {
        if slots < 2 { slots += 1; return }
        await withCheckedContinuation { waiters.append($0) }
    }
    private func release() {
        if !waiters.isEmpty { waiters.removeFirst().resume() } else { slots -= 1 }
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
        var last: UIImage?
        for f in [0.2, 0.35, 0.5] {
            guard let cg = try? await gen.image(at: CMTime(seconds: dur.seconds * f, preferredTimescale: 600)).image else { continue }
            let img = UIImage(cgImage: cg)
            last = img
            if !isDark(cg) { return img }
        }
        return last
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
            fetch(0.2)
            DispatchQueue.main.asyncAfter(deadline: .now() + 40) { [weak self] in self?.finish(nil) }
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
            if dark, self.tries < 2 {
                self.tries += 1
                self.fetch(self.tries == 1 ? 0.35 : 0.5)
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

    var body: some View {
        ZStack {
            if mv.cover != nil {
                MusicCoverFill(cover: mv.cover)
            } else if let img {
                Image(uiImage: img).resizable().scaledToFill()
            } else if flat640 {
                Color.white.opacity(0.08)
                Image(systemName: "play.fill").font(.system(size: 22)).foregroundStyle(.white.opacity(0.35))
            } else {
                LinearGradient(colors: [Color(white: 0.28), Color(white: 0.12)], startPoint: .topLeading, endPoint: .bottomTrailing)
                Image(systemName: "music.note.tv").font(.system(size: 30)).foregroundStyle(.white.opacity(0.35))
            }
        }
        .task(id: mv.id) {
            guard mv.cover == nil else { return }
            if let c = MVThumbs.shared.cached(mv.id) { img = c; return }
            try? await Task.sleep(nanoseconds: 250_000_000)   // 快速滑过的格子不截
            if Task.isCancelled { return }
            img = await MVThumbs.shared.thumb(mv)
        }
    }
}
