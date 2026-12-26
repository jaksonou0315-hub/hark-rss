import SwiftUI
import UIKit
import CryptoKit
import UniformTypeIdentifiers

// 821 添加本地文件：文件选择多选，电子书走统一导入，其余复制进本机文件（Documents）并重扫各库
// 828 修「选定点打开没反应」：回调只收 URL，等选择器收完（0.45s）再导入，复制移后台。
// 859 添加来源弹窗意图：弹窗内只记意图并关闭自己，fileImporter 只挂外层文件源页一处，
// sheet onDismiss 后等 0.35s 再打开选择器，避免弹窗里挂选择器的呈现冲突。
// 881 重写导入核心：按类型分流到 Documents/本机导入/{音乐,有声书,影视,漫画,字幕歌词封面,直播源}
// 并登记到各库真扫范围（旧版全堆 Documents 根，多数库扫不到）；不支持格式逐个明说不复制；
// 同名内容不同原子替换、同内容跳过（不再生成「名字 2」）；临时文件+分块复制可取消、空间预检、
// 后台保活；导入遮罩改全屏 cover 盖住顶栏/底栏，导入中再选一批排队不静默吞；
// 结果弹窗 presenter 不在场/sheet 开着时暂存，回文件源再弹并标明上次结果。
enum AddSourceAction859 { case localFiles }

/// 881 跨线程取消旗（复制在后台线程跑，遮罩取消按钮在主线程置位）
final class LocalImportCancelBox881: @unchecked Sendable {
    private let lock = NSLock()
    private var flag = false
    var cancelled: Bool { lock.lock(); defer { lock.unlock() }; return flag }
    func cancel() { lock.lock(); flag = true; lock.unlock() }
    func reset881() { lock.lock(); flag = false; lock.unlock() }
}

/// 875 H22 导入结果全局中心：结果弹窗不再挂在可能已 pop 的页面上，
/// 也不与 sheet 呈现冲突被吞。多个入口（文件源根/添加文件源页）各自
/// 注册 presenter，只有当前最上层入口呈现；上层 pop 后自动落回根入口。
/// 881 扩展：全屏遮罩状态/进度/取消/排队批次/结果暂存都在这里，
/// 两个入口共用同一份，导入中第二批排队、结果不被 sheet 盖、不悬空丢失。
@MainActor
final class LocalImportCenter875: ObservableObject {
    static let shared = LocalImportCenter875()
    @Published var message: String? = nil
    @Published var importing = false
    @Published var coverShown881 = false          // 881 全屏导入遮罩（盖顶栏/底栏）
    @Published var progressText881 = ""
    @Published var cancelRequested881 = false
    @Published var queuedCount881 = 0
    var cancelBox881 = LocalImportCancelBox881()
    private var queuedBatches881: [[URL]] = []
    private var messageStale881 = false            // 结果暂存期间 presenter 离场过，回页标明上次结果
    private var presenters875: [UUID] = []
    var topPresenter875: UUID? { presenters875.last }
    func register875(_ id: UUID) {
        // 883 最近出现的最上层：重复出现（切 tab 回来/pop 回根）移到末尾，
        // 免得遮罩/结果弹窗门控在已不在场的旧 presenter 上、导入了却什么都不显示
        presenters875.removeAll { $0 == id }
        presenters875.append(id)
        // 881 暂存结果等到回文件源才弹：标明是上次导入结果，不冒充刚导入的
        if messageStale881, let m = message, !m.hasPrefix("上次导入结果") {
            message = "上次导入结果：\n" + m
        }
        messageStale881 = false
    }
    func unregister875(_ id: UUID) {
        presenters875.removeAll { $0 == id }
        if presenters875.isEmpty, message != nil { messageStale881 = true }
    }
    /// 881 结果入账：没人能弹就暂存（回页再弹）；已有未确认结果就合并，不覆盖丢失
    func postMessage881(_ text: String) {
        if let m = message {
            message = m + "\n———\n" + text
        } else if presenters875.isEmpty {
            message = "上次导入结果：\n" + text
        } else {
            message = text
        }
    }
    func enqueueBatch881(_ urls: [URL]) {
        queuedBatches881.append(urls)
        queuedCount881 = queuedBatches881.count
    }
    func dequeueBatch881() -> [URL]? {
        guard !queuedBatches881.isEmpty else { return nil }
        let b = queuedBatches881.removeFirst()
        queuedCount881 = queuedBatches881.count
        return b
    }
    func requestCancel881() {
        cancelRequested881 = true
        cancelBox881.cancel()
    }
    private init() {}
}

@MainActor
enum LocalFileImport821 {
    // MARK: - 分流计划

    enum Kind881: String {
        case music, audiobook, video, comic, live, sidecar, ebook, font, podcast, unsupported
    }

    struct Plan881 {
        var url: URL
        var name: String
        var destName: String
        var kind: Kind881
        var destSub881: String? = nil     // 本机导入/<子目录>；ebook/font/podcast 不落这里
        var matched881 = false            // sidecar 已配上主文件（放进主文件同目录）
        var txtSubtitle881 = false
        var sample881 = false
        var reason881: String? = nil      // 不支持原因
    }

    static let rootSub881 = "本机导入"
    static func documents881() -> URL {
        FileManager.default.urls(for: .documentDirectory, in: .userDomainMask)[0]
    }
    static func destDir881(_ sub: String) -> URL {
        documents881().appendingPathComponent(rootSub881, isDirectory: true)
            .appendingPathComponent(sub, isDirectory: true)
    }
    private static func remoteDir881(_ sub: String) -> RemoteFile {
        RemoteFile(id: "/\(rootSub881)/\(sub)", name: sub, path: "/\(rootSub881)/\(sub)", isDir: true)
    }

    /// 已在目标目录里的文件名 stem（小写），sidecar 配对用
    private static func existingStems881(_ sub: String) -> Set<String> {
        let items = (try? FileManager.default.contentsOfDirectory(atPath: destDir881(sub).path)) ?? []
        return Set(items.map { ($0 as NSString).deletingPathExtension.lowercased() })
    }

    private static func unsupportedReason881(_ ext: String) -> String {
        switch ext {
        case "mobi", "azw3", "azw", "kepub": return "电子书格式不支持，请转 EPUB / TXT / PDF"
        case "7z": return "7z 压缩包不支持，漫画请用 CBZ / ZIP / CBR / RAR"
        case "sup", "idx", "sub": return "图形字幕不支持挂载，请用 SRT / ASS / VTT 文本字幕"
        case "doc", "docx", "xls", "xlsx", "ppt", "pptx": return "办公文档不支持"
        case "exe", "dmg", "ipa", "apk": return "安装包不支持"
        case "": return "没有扩展名，认不出类型"
        default: return "不支持的格式"
        }
    }

    private static func classify881(_ urls: [URL]) -> [Plan881] {
        struct Raw881 { var url: URL; var name: String; var ext: String; var stem: String; var isDir: Bool }
        let raws: [Raw881] = urls.map { u in
            let name = u.lastPathComponent
            return Raw881(url: u, name: name, ext: u.pathExtension.lowercased(),
                          stem: (name as NSString).deletingPathExtension,
                          isDir: (try? u.resourceValues(forKeys: [.isDirectoryKey]))?.isDirectory ?? false)
        }
        // 同批主文件 stem + 各目录已有 stem，sidecar 配对判定
        func batchStems881(_ pred: (Raw881) -> Bool) -> Set<String> {
            Set(raws.filter(pred).map { $0.stem.lowercased() })
        }
        let musicStems = batchStems881 { FileKinds.audio.contains($0.ext) && $0.ext != "m4b" }
            .union(existingStems881("音乐"))
        let bookStems = batchStems881 { $0.ext == "m4b" }.union(existingStems881("有声书"))
        let videoStems = batchStems881 { FileKinds.video.contains($0.ext) }
            .union(existingStems881("影视"))
        let comicStems = batchStems881 { ["cbz", "cbr", "zip", "rar"].contains($0.ext) }
            .union(existingStems881("漫画"))
        let batchHasMusic = raws.contains { FileKinds.audio.contains($0.ext) && $0.ext != "m4b" }
        let batchHasBook = raws.contains { $0.ext == "m4b" }
        let batchHasVideo = raws.contains { FileKinds.video.contains($0.ext) }
        let batchHasComic = raws.contains { ["cbz", "cbr", "zip", "rar"].contains($0.ext) }

        // 歌词模糊配对（去曲序号）：与扫描 lyricKey 同口径
        func lyricMatch881(_ stem: String, _ stems: Set<String>) -> Bool {
            if stems.contains(stem.lowercased()) { return true }
            let k = MusicStore.lyricKey(stem)
            return !k.isEmpty && stems.contains { MusicStore.lyricKey($0) == k }
        }

        // 888 字幕配对：剥语言后缀后配（Movie.mkv + Movie.chs.srt 判已配），
        // 与播放器 sidecar 边界匹配同口径（SubtitleService.stemCandidates888）
        let videoStemsN888 = Set(videoStems.map { SubtitleService.normalizedStem888($0) })
        let musicStemsN888 = Set(musicStems.map { SubtitleService.normalizedStem888($0) })
        let bookStemsN888 = Set(bookStems.map { SubtitleService.normalizedStem888($0) })
        func subMatch881(_ stem: String, _ normalized: Set<String>) -> Bool {
            SubtitleService.stemCandidates888(stem).contains { normalized.contains($0) }
        }

        return raws.map { r in
            var p = Plan881(url: r.url, name: r.name, destName: r.name, kind: .unsupported)
            if r.name.hasPrefix(".") {
                p.reason881 = "隐藏文件不导入"
                return p
            }
            if r.isDir {
                p.reason881 = "文件夹不支持，请选里面的文件"
                return p
            }
            // 双扩展名：歌名.lrc.txt / 电影.srt.txt 按内层类型，落盘去掉 .txt
            var ext = r.ext
            var stem = r.stem
            if ext == "txt" {
                let inner = (stem as NSString).pathExtension.lowercased()
                if ["lrc", "ttml", "srt", "ass", "ssa", "vtt", "smi"].contains(inner) {
                    ext = inner
                    p.destName = stem
                    stem = (stem as NSString).deletingPathExtension
                }
            }
            let stemKey = stem.lowercased()
            switch ext {
            case "m4b":
                p.kind = .audiobook; p.destSub881 = "有声书"
            case _ where FileKinds.audio.contains(ext):
                p.kind = .music; p.destSub881 = "音乐"
            case _ where FileKinds.video.contains(ext):
                p.kind = .video; p.destSub881 = "影视"
                let low = r.name.lowercased()
                p.sample881 = low.contains("sample") || r.name.contains("样本")
            case "cbz", "cbr", "zip", "rar":
                p.kind = .comic; p.destSub881 = "漫画"
            case "m3u", "m3u8":
                p.kind = .live; p.destSub881 = "直播源"
            case "opml":
                p.kind = .podcast
            case "ttf", "otf", "ttc":
                p.kind = .font
            case "lrc", "ttml":
                p.kind = .sidecar
                if lyricMatch881(stem, musicStems) || subMatch881(stem, musicStemsN888) { p.destSub881 = "音乐"; p.matched881 = true }
                else if lyricMatch881(stem, bookStems) || subMatch881(stem, bookStemsN888) { p.destSub881 = "有声书"; p.matched881 = true }
                else { p.destSub881 = "字幕歌词封面" }
            case "cue":
                p.kind = .sidecar
                // CUE 按文件内容里的 FILE 名配整轨，放进音乐目录扫描才读得到
                if batchHasMusic || !existingStems881("音乐").isEmpty {
                    p.destSub881 = "音乐"; p.matched881 = true
                } else if batchHasBook {
                    p.destSub881 = "有声书"; p.matched881 = true
                } else { p.destSub881 = "字幕歌词封面" }
            case "srt", "ass", "ssa", "vtt", "smi":
                p.kind = .sidecar
                // 888：Movie.chs.srt 剥语言后缀配 Movie.mkv，不再判未配
                if subMatch881(stem, videoStemsN888) { p.destSub881 = "影视"; p.matched881 = true }
                else if subMatch881(stem, musicStemsN888) { p.destSub881 = "音乐"; p.matched881 = true }
                else if subMatch881(stem, bookStemsN888) { p.destSub881 = "有声书"; p.matched881 = true }
                else { p.destSub881 = "字幕歌词封面" }
            case "txt", "text", "epub", "pdf":
                // txt 同批/已有同名主文件时按字幕分流，否则电子书
                if ext == "txt" || ext == "text" {
                    if subMatch881(stem, videoStemsN888) {
                        p.kind = .sidecar; p.destSub881 = "影视"; p.matched881 = true; p.txtSubtitle881 = true
                        return p
                    }
                    if subMatch881(stem, musicStemsN888) || subMatch881(stem, bookStemsN888) {
                        p.kind = .sidecar; p.matched881 = true; p.txtSubtitle881 = true
                        p.destSub881 = subMatch881(stem, musicStemsN888) ? "音乐" : "有声书"
                        return p
                    }
                }
                p.kind = .ebook
            case _ where FileKinds.image.contains(ext):
                p.kind = .sidecar
                if musicStems.contains(stemKey) { p.destSub881 = "音乐"; p.matched881 = true }
                else if videoStems.contains(stemKey) { p.destSub881 = "影视"; p.matched881 = true }
                else if comicStems.contains(stemKey) { p.destSub881 = "漫画"; p.matched881 = true }
                else if bookStems.contains(stemKey) { p.destSub881 = "有声书"; p.matched881 = true }
                else if ["cover", "folder", "front", "albumart", "album", "封面"].contains(stemKey) {
                    // 通用封面名：跟同批主文件走，扫描的 folder cover 才认
                    if batchHasMusic { p.destSub881 = "音乐"; p.matched881 = true }
                    else if batchHasVideo { p.destSub881 = "影视"; p.matched881 = true }
                    else if batchHasComic { p.destSub881 = "漫画"; p.matched881 = true }
                    else if batchHasBook { p.destSub881 = "有声书"; p.matched881 = true }
                    else { p.destSub881 = "字幕歌词封面" }
                } else { p.destSub881 = "字幕歌词封面" }
            default:
                p.reason881 = unsupportedReason881(ext)
            }
            return p
        }
    }

    // MARK: - 拷贝（后台，可取消，原子替换）

    struct CopyJob881: Sendable {
        var src: URL
        var dest: URL
        var name: String
        var kind: Kind881
        var matched881: Bool
    }

    enum CopyStatus881: Sendable {
        case copied, updated, skippedSame, failed(String), cancelled
    }

    struct CopyOutcome881: Sendable {
        var job: CopyJob881
        var status: CopyStatus881
    }

    private struct Cancelled881: Error {}

    nonisolated private static func sha256881(_ url: URL, _ box: LocalImportCancelBox881) throws -> String {
        let fh = try FileHandle(forReadingFrom: url)
        defer { try? fh.close() }
        var hasher = SHA256()
        while true {
            if box.cancelled { throw Cancelled881() }
            let chunk = try fh.read(upToCount: 1 << 20) ?? Data()
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().map { String(format: "%02x", $0) }.joined()
    }

    /// 分块复制到同目录临时件（取消可中断大文件）；coordinator 保证 iCloud 占位文件先下载
    nonisolated private static func copyOne881(_ job: CopyJob881, _ box: LocalImportCancelBox881) -> CopyStatus881 {
        let fm = FileManager.default
        let dir = job.dest.deletingLastPathComponent()
        do { try fm.createDirectory(at: dir, withIntermediateDirectories: true) }
        catch { return .failed("建目录失败：\(error.localizedDescription)") }
        var isDir: ObjCBool = false
        if fm.fileExists(atPath: job.dest.path, isDirectory: &isDir), isDir.boolValue {
            return .failed("同名文件夹占位，无法覆盖")
        }
        let tmp = dir.appendingPathComponent(".hark-import-\(UUID().uuidString).tmp")
        defer { try? fm.removeItem(at: tmp) }
        let scoped = job.src.startAccessingSecurityScopedResource()
        defer { if scoped { job.src.stopAccessingSecurityScopedResource() } }
        var thrown: Error?
        var coordError: NSError?
        NSFileCoordinator().coordinate(readingItemAt: job.src, options: [], error: &coordError) { readURL in
            do {
                guard fm.createFile(atPath: tmp.path, contents: nil) else {
                    throw AppError.message("临时文件建不出来")
                }
                let reader = try FileHandle(forReadingFrom: readURL)
                defer { try? reader.close() }
                let writer = try FileHandle(forWritingTo: tmp)
                defer { try? writer.close() }
                while true {
                    if box.cancelled { throw Cancelled881() }
                    let chunk = try reader.read(upToCount: 1 << 20) ?? Data()
                    if chunk.isEmpty { break }
                    try writer.write(contentsOf: chunk)
                }
                try writer.synchronize()
            } catch { thrown = error }
        }
        if let coordError { return .failed(coordError.localizedDescription) }
        if thrown is Cancelled881 { return .cancelled }
        if let thrown { return .failed(thrown.localizedDescription) }
        // 同名：同内容跳过，内容不同原子替换，不再生成「名字 2」编号副本
        if fm.fileExists(atPath: job.dest.path) {
            do {
                let tmpSize = (try tmp.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? -1
                let destSize = (try job.dest.resourceValues(forKeys: [.fileSizeKey])).fileSize ?? -2
                if tmpSize == destSize, try sha256881(tmp, box) == sha256881(job.dest, box) {
                    return .skippedSame
                }
                _ = try fm.replaceItemAt(job.dest, withItemAt: tmp, backupItemName: nil, options: [])
                return .updated
            } catch is Cancelled881 {
                return .cancelled
            } catch {
                return .failed("替换旧文件失败：\(error.localizedDescription)")
            }
        }
        do {
            try fm.moveItem(at: tmp, to: job.dest)
            return .copied
        } catch {
            return .failed(error.localizedDescription)
        }
    }

    nonisolated private static func copyAll881(_ jobs: [CopyJob881], _ box: LocalImportCancelBox881,
                                               _ progress: @escaping @Sendable (Int, Int, String) -> Void) -> [CopyOutcome881] {
        var out: [CopyOutcome881] = []
        for (i, job) in jobs.enumerated() {
            if box.cancelled {
                out.append(CopyOutcome881(job: job, status: .cancelled))
                continue
            }
            progress(i + 1, jobs.count, job.name)
            out.append(CopyOutcome881(job: job, status: copyOne881(job, box)))
        }
        return out
    }

    // MARK: - 歌词缓存失效

    /// 881 新 lrc/ttml 落盘（或同名歌曲被替换）后失效对应曲目歌词缓存：
    /// 857 只在扫描配到 ttml 时绕缓存，lrc 更新/新增仍被旧缓存挡住，这里补齐。
    /// 已入库曲目按同名（含模糊名）找；同批新歌还没扫出来时按确定性 track id 预删。
    private static func invalidateLyrics881(stems: Set<String>, local: MediaSource?) {
        guard !stems.isEmpty else { return }
        let keys = Set(stems.map { MusicStore.lyricKey($0) }.filter { !$0.isEmpty })
        func hit881(_ stem: String) -> Bool {
            stems.contains(stem.lowercased()) || keys.contains(MusicStore.lyricKey(stem))
        }
        var ids = Set<String>()
        for t in MusicStore.allTracks where hit881(t.file.baseName) { ids.insert(t.id) }
        if let local {
            for sub in ["音乐", "有声书"] {
                let items = (try? FileManager.default.contentsOfDirectory(atPath: destDir881(sub).path)) ?? []
                for name in items where FileKinds.audio.contains((name as NSString).pathExtension.lowercased()) {
                    let stem = (name as NSString).deletingPathExtension
                    if hit881(stem) {
                        ids.insert(local.id.uuidString + ":/\(rootSub881)/\(sub)/\(name)")
                    }
                }
            }
        }
        for id in ids {
            try? FileManager.default.removeItem(at: Lyrics.cacheURL(id))
            UserDefaults.standard.removeObject(forKey: "lyrics.ttmlFail857.\(id)")
            UserDefaults.standard.removeObject(forKey: "lyrics.ttmlFailFile857.\(id)")
        }
    }

    // MARK: - 主流程

    /// 881 兼容入口：「用 Hark 打开」/拖放导入（分区外调用方自管 importing 旗）走同一核心，
    /// 遮罩/取消/排队批次一并处理，结果字符串交回调用方入账
    static func handleAsync828(_ urls: [URL]) async -> String {
        let center = LocalImportCenter875.shared
        center.cancelRequested881 = false
        center.cancelBox881.reset881()
        center.coverShown881 = true
        var results = [await run881(urls, center: center)]
        while !center.cancelBox881.cancelled, let next = center.dequeueBatch881() {
            results.append(await run881(next, center: center))
        }
        if center.cancelBox881.cancelled {
            var dropped = 0
            while center.dequeueBatch881() != nil { dropped += 1 }
            if dropped > 0 { results.append("排队的 \(dropped) 批已一并取消") }
        }
        center.coverShown881 = false
        return results.joined(separator: "\n———\n")
    }

    static func run881(_ urls: [URL], center: LocalImportCenter875) async -> String {
        let box = center.cancelBox881
        // 同批重复选择去重（同 URL 只导入一次）
        var seen = Set<String>()
        let unique = urls.filter { seen.insert($0.absoluteString).inserted }
        let plans = classify881(unique)
        let unsupported = plans.filter { $0.kind == .unsupported }
        let copyPlans = plans.filter { $0.destSub881 != nil }
        let ebookPlans = plans.filter { $0.kind == .ebook }
        let fontPlans = plans.filter { $0.kind == .font }
        let opmlPlans = plans.filter { $0.kind == .podcast }
        let sampleCount = plans.filter { $0.sample881 }.count
        let txtSubCount = plans.filter { $0.txtSubtitle881 }.count

        func unsupportedLines881() -> [String] {
            guard !unsupported.isEmpty else { return [] }
            var lines = unsupported.prefix(30).map { "不支持：\($0.name)（\($0.reason881 ?? "不支持的格式")）" }
            if unsupported.count > 30 { lines.append("…等共 \(unsupported.count) 个不支持，未复制") }
            return lines
        }

        // 空间预检：整批不够就整批不导，不导一半才爆
        let needBytes: Int64 = (copyPlans + ebookPlans + fontPlans).reduce(0) { sum, p in
            sum + Int64((try? p.url.resourceValues(forKeys: [.fileSizeKey]))?.fileSize ?? 0)
        }
        if needBytes > 0,
           let avail = (try? documents881().resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey]))?
               .volumeAvailableCapacityForImportantUsage,
           needBytes > avail {
            let need = ByteCountFormatter.string(fromByteCount: needBytes, countStyle: .file)
            let have = ByteCountFormatter.string(fromByteCount: avail, countStyle: .file)
            return (["存储空间不足：这批需要约 \(need)，可用约 \(have)，未导入任何文件"]
                    + unsupportedLines881()).joined(separator: "\n")
        }

        var cancelledCount = 0
        var failedLines: [String] = []

        // 1) 拷贝阶段（后台分块，可取消）
        let jobs: [CopyJob881] = copyPlans.map { p in
            CopyJob881(src: p.url,
                       dest: destDir881(p.destSub881!).appendingPathComponent(p.destName),
                       name: p.name, kind: p.kind, matched881: p.matched881)
        }
        center.progressText881 = jobs.isEmpty ? "准备导入…" : "正在导入 0/\(jobs.count)"
        let outcomes: [CopyOutcome881] = jobs.isEmpty ? [] : await Task.detached(priority: .userInitiated) {
            copyAll881(jobs, box) { done, total, name in
                Task { @MainActor in center.progressText881 = "正在导入 \(done)/\(total)：\(name)" }
            }
        }.value

        // 按类型统计
        func tally881(_ kind: Kind881) -> (landed: Int, updated: Int, skipped: Int) {
            var landed = 0, updated = 0, skipped = 0
            for o in outcomes where o.job.kind == kind {
                switch o.status {
                case .copied: landed += 1
                case .updated: landed += 1; updated += 1
                case .skippedSame: skipped += 1
                case .failed, .cancelled: break
                }
            }
            return (landed, updated, skipped)
        }
        var sidecarMatched = 0, sidecarUnmatched = 0
        var landedSubs = Set<String>()       // 有文件落盘的子目录（登记用）
        var liveDests: [(name: String, dest: URL)] = []
        var lyricStems = Set<String>()
        for o in outcomes {
            switch o.status {
            case .cancelled:
                cancelledCount += 1
            case .failed(let why):
                failedLines.append("失败：\(o.job.name)（\(why)）")
            case .copied, .updated, .skippedSame:
                let sub = o.job.dest.deletingLastPathComponent().lastPathComponent
                landedSubs.insert(sub)
                if o.job.kind == .sidecar {
                    if o.job.matched881 { sidecarMatched += 1 } else { sidecarUnmatched += 1 }
                }
                if o.job.kind == .live {
                    liveDests.append((o.job.dest.deletingPathExtension().lastPathComponent, o.job.dest))
                }
                let ext = o.job.dest.pathExtension.lowercased()
                if ext == "lrc" || ext == "ttml" {
                    lyricStems.insert(o.job.dest.deletingPathExtension().lastPathComponent.lowercased())
                }
                if case .updated = o.status, o.job.kind == .music || o.job.kind == .audiobook {
                    // 同名歌曲内容被替换：内嵌歌词可能变了，缓存一并失效
                    lyricStems.insert(o.job.dest.deletingPathExtension().lastPathComponent.lowercased())
                }
            }
        }

        // 2) 登记到各库真扫范围（幂等：已登记的 addFolder 自带重扫/排队）
        let local = SourceStore.shared.sources.first { $0.kind == .local }
        var registerNote: String?
        if !landedSubs.isEmpty {
            if let local {
                if landedSubs.contains("音乐") {
                    MusicStore.shared.addFolder(source: local, dir: remoteDir881("音乐"), kind: .music)
                }
                if landedSubs.contains("有声书") {
                    MusicStore.store(forKind: .audiobook)
                        .addFolder(source: local, dir: remoteDir881("有声书"), kind: .audiobook)
                }
                if landedSubs.contains("影视") {
                    LibraryStore.shared.addFolder(source: local, dir: remoteDir881("影视"))
                    // addFolder 已登记时不重扫，补一脚增量扫描（Library scan 自带排队合并）
                    Task { await LibraryStore.shared.scan(force: false, newOnly: true) }
                }
                if landedSubs.contains("漫画") {
                    // 真路径选 ReadingStore（cbz/cbr/zip/rar 都扫）；MYZ scanDocuments 只扫
                    // Documents/漫画 并导入后移走源文件，我们的目录不在它范围，不会被误删
                    ReadingStore.shared.add(source: local, dir: remoteDir881("漫画"), kind: .comic)
                }
            } else {
                registerNote = "没找到本机文件源：文件已复制到「本机导入」，但没登记进各库，请到文件源确认本机文件"
            }
        }
        invalidateLyrics881(stems: lyricStems, local: local)

        // 3) 直播源订阅（file:// 本地文件，refresh 走 URLSession 读本地文件）
        var liveAdded = 0
        if !liveDests.isEmpty {
            if box.cancelled {
                cancelledCount += liveDests.count
            } else {
                for item in liveDests {
                    await LiveTVStore816.shared.addSubscription(
                        name: item.name, url: item.dest.absoluteString, epgURL: "")
                    liveAdded += 1
                }
            }
        }

        // 4) 字体：真进电子书阅读字体（YUEFontManager 复制+注册），不堆 sidecar 目录当摆设
        var fontAdded = 0
        for p in fontPlans {
            if box.cancelled { cancelledCount += 1; continue }
            center.progressText881 = "正在导入字体：\(p.name)"
            let scoped = p.url.startAccessingSecurityScopedResource()
            do {
                _ = try YUEFontManager.shared.importFont(from: p.url)
                fontAdded += 1
            } catch {
                failedLines.append("失败：\(p.name)（\(error.localizedDescription)）")
            }
            if scoped { p.url.stopAccessingSecurityScopedResource() }
        }

        // 5) OPML：逐个真订阅（已订阅跳过，失败逐个报）
        var podAdded = 0, podAlready = 0
        var podFailed: [String] = []
        for p in opmlPlans {
            if box.cancelled { cancelledCount += 1; continue }
            let scoped = p.url.startAccessingSecurityScopedResource()
            let data = try? Data(contentsOf: p.url)
            if scoped { p.url.stopAccessingSecurityScopedResource() }
            guard let data else {
                failedLines.append("失败：\(p.name)（读不到文件）")
                continue
            }
            let items = PodcastStore.parseOPML(Lyrics.decode(data))
            if items.isEmpty {
                failedLines.append("失败：\(p.name)（没解析到订阅源）")
                continue
            }
            for (i, item) in items.enumerated() {
                if box.cancelled { cancelledCount += items.count - i; break }
                if PodcastStore.shared.subscribed(item.feed) != nil { podAlready += 1; continue }
                center.progressText881 = "播客订阅 \(i + 1)/\(items.count)：\(item.title)"
                do {
                    _ = try await PodcastStore.shared.subscribe(item.feed, via: "OPML")
                    podAdded += 1
                } catch {
                    podFailed.append(item.title)
                }
            }
        }

        // 6) 电子书：等统一导入真结果拼进总结果（分工 B 的 completion 回调）
        var ebookLine: String?
        if !ebookPlans.isEmpty {
            if box.cancelled {
                cancelledCount += ebookPlans.count
            } else {
                center.progressText881 = "电子书导入中（\(ebookPlans.count) 本）…"
                let bookURLs = ebookPlans.map(\.url)
                let msg: String = await withCheckedContinuation { cont in
                    YUEBridge.library.importBooks(bookURLs) { result in
                        cont.resume(returning: result)
                    }
                }
                ebookLine = "电子书：\(msg)"
            }
        }

        // 7) 结果文案：进了哪个库各几个
        var lines: [String] = []
        func categoryLine881(_ kind: Kind881, _ label: String, _ unit: String) {
            let t = tally881(kind)
            guard t.landed > 0 || t.skipped > 0 else { return }
            var s = "\(label) \(t.landed) \(unit)"
            if t.updated > 0 { s += "（含同名更新 \(t.updated)）" }
            if t.skipped > 0 { s += "，同内容已存在跳过 \(t.skipped)" }
            lines.append(s)
        }
        categoryLine881(.music, "音乐库", "首")
        categoryLine881(.audiobook, "有声书库", "个")
        categoryLine881(.video, "影视库", "个")
        categoryLine881(.comic, "漫画库", "个")
        if let ebookLine { lines.append(ebookLine) }
        if liveAdded > 0 {
            lines.append("直播源 \(liveAdded) 个已添加，正在后台刷新（直播页查看）")
        }
        if podAdded > 0 || podAlready > 0 || !podFailed.isEmpty {
            var s = "播客 OPML：新增订阅 \(podAdded) 个"
            if podAlready > 0 { s += "，已订阅跳过 \(podAlready)" }
            if !podFailed.isEmpty {
                s += "，失败 \(podFailed.count) 个（\(podFailed.prefix(10).joined(separator: "、"))\(podFailed.count > 10 ? "…" : "")）"
            }
            lines.append(s)
        }
        if fontAdded > 0 { lines.append("字体 \(fontAdded) 个已进电子书阅读字体（阅读设置里选）") }
        if sidecarMatched > 0 {
            lines.append("字幕/歌词/封面 \(sidecarMatched) 个已配上主文件，放进同目录")
        }
        if sidecarUnmatched > 0 {
            lines.append("字幕/歌词/封面 \(sidecarUnmatched) 个没找到对应主文件，已放「本机导入/字幕歌词封面」；主文件还没导入的话，把主文件和字幕同批一起选即可配上（Movie.mkv + Movie.chs.srt 这种带语言后缀的名字也能配，不用改名），主文件已在库里时单独再导入字幕也会自动放进同目录")
        }
        if txtSubCount > 0 {
            lines.append("其中 txt 字幕 \(txtSubCount) 个已按字幕放进主文件目录，但播放器不会自动挂载 txt，建议转 SRT / ASS")
        }
        if sampleCount > 0 {
            lines.append("含 sample/样本命名视频 \(sampleCount) 个，照常入库")
        }
        if let registerNote { lines.append(registerNote) }
        if cancelledCount > 0 {
            lines.append("已取消 \(cancelledCount) 个（已导入的不受影响）")
        }
        lines += failedLines.prefix(30)
        if failedLines.count > 30 { lines.append("…等共 \(failedLines.count) 个失败") }
        lines += unsupportedLines881()
        return lines.isEmpty ? "没有添加文件" : lines.joined(separator: "\n")
    }
}

/// 883 本地文件选择器（UIKit 顶层呈现，asCopy 拷贝导入语义与旧 fileImporter 一致：
/// 回的是 App 沙盒临时副本 URL，可直接读；多选 .item 全格式，分流/不支持判定在导入核心）
final class LocalFilePicker883: NSObject, UIDocumentPickerDelegate {
    @MainActor private static var current883: LocalFilePicker883?
    private let onPick883: ([URL]) -> Void
    private var finished885 = false   // 885 只认第一个回调（同 FolderPicker882）
    private init(_ f: @escaping ([URL]) -> Void) { onPick883 = f }

    @MainActor static func present883(_ f: @escaping ([URL]) -> Void, onFail883: @escaping () -> Void) {
        // 884 在途 guard：重复触发（双入口/状态重放）忽略，不叠弹第二个选择器
        guard current883 == nil else { return }
        let picker = LocalFilePicker883(f)
        current883 = picker   // 884 重试等待期先占位，重复 present 被 guard 拦
        present883(attempt: 0, picker: picker, onFail883: onFail883)
    }
    @MainActor private static func present883(attempt: Int, picker: LocalFilePicker883,
                                   onFail883: @escaping () -> Void) {
        guard current883 === picker else { return }
        let scenes = UIApplication.shared.connectedScenes.compactMap { $0 as? UIWindowScene }
        guard let root = (scenes.flatMap(\.windows).first { $0.isKeyWindow }
                          ?? scenes.first?.windows.first)?.rootViewController else {
            current883 = nil; onFail883(); return
        }
        var top = root
        while let presented = top.presentedViewController, !presented.isBeingDismissed {
            top = presented
        }
        // 添加来源 sheet 还在收起动画里：等它收净再呈现，免得 present 被系统吞掉
        if top.isBeingDismissed || top.transitionCoordinator != nil {
            guard attempt < 10 else { current883 = nil; onFail883(); return }
            DispatchQueue.main.asyncAfter(deadline: .now() + 0.2) {
                present883(attempt: attempt + 1, picker: picker, onFail883: onFail883)
            }
            return
        }
        let vc = UIDocumentPickerViewController(forOpeningContentTypes: [.item], asCopy: true)
        vc.delegate = picker
        vc.allowsMultipleSelection = true
        top.present(vc, animated: true)
    }
    func documentPicker(_ controller: UIDocumentPickerViewController, didPickDocumentsAt urls: [URL]) {
        guard !finished885 else { return }
        finished885 = true
        let f = onPick883
        DispatchQueue.main.async { Self.current883 = nil; f(urls) }
    }
    func documentPickerWasCancelled(_ controller: UIDocumentPickerViewController) {
        guard !finished885 else { return }
        finished885 = true
        DispatchQueue.main.async { Self.current883 = nil }
    }
}

struct LocalFileImportModifier821: ViewModifier {
    @Binding var picking: Bool
    @Binding var importing859: Bool   // 859 导入中进度（后台复制期间显示）
    var sheetOpen881: Bool = false    // 881 本页有 sheet 开着时结果弹窗等它关了再弹
    @ObservedObject private var center875 = LocalImportCenter875.shared
    @State private var presenterID875 = UUID()

    func body(content: Content) -> some View {
        content
            // 883 不再用 SwiftUI fileImporter：它与同页 fullScreenCover/alert 叠挂在
            // TabView+sheet 层级里呈现冲突，用户真机选好 m4a 点「打开」没反应、
            // 选择器不收起（881 已装仍不行，与 882 文件夹选择器同病；Player.swift
            // 字幕导入早有 fileImporter 在面板里丢回调的先例）。改 UIKit 顶层呈现
            // UIDocumentPicker(asCopy:true)，delegate 直达导入，取消静默、打不开明说。
            .onChange(of: picking) { _, on in
                guard on else { return }
                picking = false
                LocalFilePicker883.present883 { urls in
                    // 884 空回调明说，不再静默（取消走 WasCancelled 静默，不到这里）
                    guard !urls.isEmpty else {
                        center875.postMessage881("没选上文件，请重试")
                        return
                    }
                    // 881 导入进行中再选一批：排队接着跑并在遮罩上明说，不再静默吞
                    if center875.importing {
                        center875.enqueueBatch881(urls)
                        return
                    }
                    startImport881(urls)
                } onFail883: {
                    center875.postMessage881("文件选择器打不开，请重试")
                }
            }
            // 881 全屏遮罩：旧 overlay 只盖内容区，顶栏＋/底栏仍可点（能切页、再开添加弹窗）；
            // fullScreenCover 盖住全部 chrome，导入中不能切页/重复触发。只有最上层入口呈现，
            // 两个入口不会抢着各弹一份。
            .fullScreenCover(isPresented: Binding(
                get: { center875.coverShown881 && center875.topPresenter875 == presenterID875 },
                set: { _ in })) {
                cover881
            }
            .alert("添加本地文件", isPresented: Binding(
                get: {
                    center875.message != nil && center875.topPresenter875 == presenterID875
                        && !sheetOpen881 && !center875.importing && !center875.coverShown881
                },
                set: { if !$0 { center875.message = nil } })) {
                Button("好") { center875.message = nil }
            } message: { Text(center875.message ?? "") }
            .onAppear { center875.register875(presenterID875) }
            .onDisappear { center875.unregister875(presenterID875) }
    }

    private var cover881: some View {
        ZStack {
            Color.black.opacity(0.35).ignoresSafeArea()
            VStack(spacing: 14) {
                ProgressView()
                Text(center875.progressText881)
                    .font(.system(size: 15))
                    .multilineTextAlignment(.center)
                    .lineLimit(3)
                if center875.queuedCount881 > 0 {
                    Text("另有 \(center875.queuedCount881) 批已排队，导入完接着跑")
                        .font(.system(size: 13))
                        .foregroundStyle(.secondary)
                }
                Button(center875.cancelRequested881 ? "正在取消…" : "取消导入") {
                    center875.requestCancel881()
                }
                .font(.system(size: 15, weight: .semibold))
                .disabled(center875.cancelRequested881)
                .frame(minHeight: 44)
            }
            .padding(.horizontal, 24).padding(.vertical, 20)
            .frame(maxWidth: 320)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 16, style: .continuous))
            .environment(\.colorScheme, .light)
            .dynamicTypeSize(.large)   // 字号锁定
        }
        .interactiveDismissDisabled(true)
    }

    private func startImport881(_ urls: [URL]) {
        center875.importing = true
        importing859 = true
        center875.cancelRequested881 = false
        center875.cancelBox881.reset881()
        Task { @MainActor in
            // 后台保活：切后台复制不被系统立刻挂起；到期则取消剩余并清理临时件
            var bg = UIBackgroundTaskIdentifier.invalid
            let box = center875.cancelBox881
            bg = UIApplication.shared.beginBackgroundTask(withName: "local-import-881") {
                box.cancel()
                UIApplication.shared.endBackgroundTask(bg)
                bg = .invalid
            }
            defer {
                if bg != .invalid { UIApplication.shared.endBackgroundTask(bg) }
            }
            // 等选择器收完再开遮罩，避免呈现冲突吞遮罩/结果
            try? await Task.sleep(nanoseconds: 450_000_000)
            center875.coverShown881 = true
            var results: [String] = []
            var batch: [URL]? = urls
            while let b = batch {
                results.append(await LocalFileImport821.run881(b, center: center875))
                if box.cancelled {
                    // 取消连排队批次一起停，明说停了几批
                    var dropped = 0
                    while center875.dequeueBatch881() != nil { dropped += 1 }
                    if dropped > 0 { results.append("排队的 \(dropped) 批已一并取消") }
                    break
                }
                batch = center875.dequeueBatch881()
            }
            center875.coverShown881 = false
            // 遮罩收起动画期间排队的批次：重新开遮罩接着跑，结果合并成一次弹窗
            try? await Task.sleep(nanoseconds: 350_000_000)
            while !box.cancelled, let b = center875.dequeueBatch881() {
                center875.coverShown881 = true
                results.append(await LocalFileImport821.run881(b, center: center875))
                center875.coverShown881 = false
                try? await Task.sleep(nanoseconds: 350_000_000)
            }
            center875.importing = false
            importing859 = false
            center875.postMessage881(results.joined(separator: "\n———\n"))
        }
    }
}

extension View {
    func localFileImport821(picking: Binding<Bool>, importing: Binding<Bool>,
                            sheetOpen881: Bool = false) -> some View {
        modifier(LocalFileImportModifier821(picking: picking, importing859: importing,
                                           sheetOpen881: sheetOpen881))
    }
}
