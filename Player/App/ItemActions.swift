import SwiftUI
import UIKit
import AMSMB2

// MARK: - Downloads (offline copies)

struct DownloadRecord: Codable, Identifiable, Hashable {
    var id: String            // LibraryFile.id == resume key (sourceId:fileId)
    var name: String
    var title: String
    var relPath: String       // under Application Support/Downloads
    var size: Int64
    var at = Date()
}

@MainActor
final class DownloadStore: ObservableObject {
    static let shared = DownloadStore()
    @Published private(set) var records: [String: DownloadRecord] = [:]
    @Published private(set) var progress: [String: Double] = [:]     // active downloads
    @Published var lastError: String?
    /// 933 设置页下载管理行：排队/正在下分开报
    var queuedCount933: Int { queue.count }
    var activeCount933: Int { tasks.count }
    /// 933 失败/完成只挂对应文件，详情页按文件 id 过滤，不再任意详情都挂红字
    @Published var lastErrorFileId933: String?
    @Published var lastNotice933: String?
    @Published var lastNoticeFileId933: String?
    /// 933 排队中的下载（并发上限 2，排队不再显 0% 假装在下）
    @Published private(set) var queuedIds933: Set<String> = []
    private var tasks: [String: Task<Void, Never>] = [:]
    private var queue: [(MediaSource, LibraryFile, String)] = []
    /// 941 下载代次：取消后立刻重下同文件，旧任务收尾不许清新任务的
    /// progress/tasks 引用、不许写 records/错误/完成提示盖新任务
    private var gen941: [String: Int] = [:]

    static let folder: URL = {
        let d = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("Downloads", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        var u = d
        var v = URLResourceValues(); v.isExcludedFromBackup = true
        try? u.setResourceValues(v)
        return d
    }()

    private init() {
        if let d = UserDefaults.standard.data(forKey: "downloads.v1"),
           let v = try? JSONDecoder().decode([String: DownloadRecord].self, from: d) {
            records = v.filter { FileManager.default.fileExists(atPath: Self.folder.appendingPathComponent($0.value.relPath).path) }
        }
    }
    private func persist() {
        if let d = try? JSONEncoder().encode(records) { UserDefaults.standard.set(d, forKey: "downloads.v1") }
    }

    func isDownloaded(_ id: String) -> Bool { records[id] != nil }
    func localURL(_ id: String) -> URL? { records[id].map { Self.folder.appendingPathComponent($0.relPath) } }
    var totalBytes: Int64 { records.values.reduce(0) { $0 + $1.size } }

    /// Used by both players: a downloaded file plays from disk, keeping the same resume key.
    func playable(_ provider: SourceProvider, _ file: RemoteFile) async throws -> PlayableMedia {
        let key = provider.resumeKey(file)
        // 933 旧版假下载留下的本地 .strm 文本不直接播，落到下面解析真地址
        if let u = localURL(key), u.pathExtension.lowercased() != "strm" {
            let p = PlayableMedia(url: u, title: file.name, resumeKey: key)
            return file.ext == "iso" ? try await IsoServer.shared.open(p) : p
        }
        if file.ext == "strm" {
            // .strm (OpenList Strm driver etc.): a tiny text file holding the real stream URL.
            // The drive is only asked for the link at play time, so scans never hit its API.
            let d: Data
            if let u = localURL(key), let local = try? Data(contentsOf: u) { d = local }
            else { d = try await provider.fetchData(file) }
            let text = String(data: d, encoding: .utf8) ?? String(decoding: d, as: UTF8.self)
            guard let line = text.split(whereSeparator: \.isNewline).map({ $0.trimmingCharacters(in: .whitespaces) })
                    .first(where: { !$0.isEmpty && !$0.hasPrefix("#") }),
                  let u = URL(string: line) ?? URL(string: line.addingPercentEncoding(withAllowedCharacters: .urlQueryAllowed) ?? "")
            else { throw AppError.message("strm 文件里没有有效链接") }
            var p = PlayableMedia(url: u, title: file.baseName, resumeKey: key)
            p.headers["User-Agent"] = "Mozilla/5.0 (iPhone; CPU iPhone OS 18_0 like Mac OS X)"
            return p
        }
        let p = try await provider.playable(file)
        if file.ext == "iso" {
            do { return try await IsoServer.shared.open(p) }
            catch IsoError.bad(let m) { throw AppError.message("ISO：\(m)") }
        }
        return p
    }

    func enqueue(_ files: [LibraryFile], title: String) {
        var added933 = 0
        for f in files where records[f.id] == nil && progress[f.id] == nil {
            guard let src = SourceStore.shared.source(f.sourceId) else {
                // 933 来源已删不再静默跳过
                lastError = "\(f.file.name) 下载不了：文件源已删除"
                lastErrorFileId933 = f.id
                continue
            }
            progress[f.id] = 0
            gen941[f.id, default: 0] += 1
            queue.append((src, f, title))
            added933 += 1
        }
        if added933 == 0, !files.isEmpty, lastErrorFileId933 == nil || !files.contains(where: { $0.id == lastErrorFileId933 }) {
            lastNotice933 = files.allSatisfy { records[$0.id] != nil } ? "已经下载过了" : "已经在下载队列里了"
            lastNoticeFileId933 = files.first?.id
        }
        queuedIds933 = Set(queue.map { $0.1.id })
        pump()
    }

    private func pump() {
        while tasks.count < 2, !queue.isEmpty {
            let (src, f, title) = queue.removeFirst()
            queuedIds933 = Set(queue.map { $0.1.id })
            let gen = gen941[f.id] ?? 0
            tasks[f.id] = Task { [weak self] in
                await self?.run(src, f, title, gen: gen)
                // 941 旧代收尾不清新代任务引用（新任务仍可取消、并发计数不乱）
                if self?.gen941[f.id] == gen {
                    self?.tasks[f.id] = nil
                    self?.pump()
                }
            }
        }
    }

    private func isCurrent941(_ id: String, _ gen: Int) -> Bool { gen941[id] == gen }

    func cancel(_ id: String) {
        gen941[id, default: 0] += 1   // 941 旧任务一切收尾写入失效
        tasks[id]?.cancel(); tasks[id] = nil
        queue.removeAll { $0.1.id == id }
        queuedIds933 = Set(queue.map { $0.1.id })
        progress[id] = nil
        pump()
    }

    func delete(_ id: String) {
        if let u = localURL(id) { try? FileManager.default.removeItem(at: u) }
        records[id] = nil
        if lastErrorFileId933 == id { lastError = nil; lastErrorFileId933 = nil }
        if lastNoticeFileId933 == id { lastNotice933 = nil; lastNoticeFileId933 = nil }
        persist()
    }

    private func run(_ src: MediaSource, _ f: LibraryFile, _ title: String, gen: Int) async {
        var safe = f.file.name.replacingOccurrences(of: "/", with: "_")
        // 933 .strm 只是存真实地址的文本：先解析出真地址再下，落盘名换成真扩展名，
        // 不再把几百字节的文本当成已下载的影片（原 provider.playable 直下 .strm 本体）
        var strmURL933: PlayableMedia?
        if f.file.ext == "strm" {
            do {
                let p = try await playable(SourceStore.shared.provider(for: src), f.file)
                // 933 .strm 指向 HLS/DASH 流时下到的只是播放列表文本，不能假装离线下载
                if ["m3u8", "mpd"].contains(p.url.pathExtension.lowercased()) {
                    throw AppError.message("该 .strm 是流媒体地址，不能离线下载，只能在线播放")
                }
                strmURL933 = p
                let ext = p.url.pathExtension.lowercased()
                if !ext.isEmpty, ext != "strm" {
                    safe = (safe as NSString).deletingPathExtension + "." + ext
                }
            } catch {
                guard isCurrent941(f.id, gen) else { return }
                if !(error is CancellationError) && !Task.isCancelled {
                    lastError = "\(f.file.name) 下载失败：\(error.localizedDescription)"
                    lastErrorFileId933 = f.id
                }
                progress[f.id] = nil
                return
            }
        }
        var strmContentType941: String?
        let rel = UUID().uuidString.prefix(8) + "-" + safe
        let dest = Self.folder.appendingPathComponent(String(rel))
        do {
            let provider = SourceStore.shared.provider(for: src)
            // 941 .strm 已解析真地址走 HTTP，不走 SMB 把 .strm 文本本体下回来
            if let smb = provider as? SMBProvider, strmURL933 == nil {
                try await smb.download(f.file, to: dest) { [weak self] p in
                    Task { @MainActor in
                        if let self, self.isCurrent941(f.id, gen), self.progress[f.id] != nil { self.progress[f.id] = p }
                    }
                }
            } else {
                let p: PlayableMedia
                if let strmURL933 { p = strmURL933 } else { p = try await provider.playable(f.file) }
                if p.url.isFileURL {
                    try FileManager.default.copyItem(at: p.url, to: dest)
                } else {
                    var req = URLRequest(url: p.url)
                    for (k, v) in p.headers { req.setValue(v, forHTTPHeaderField: k) }
                    let (tmp, ct941) = try await HTTPDownloader.download(req) { [weak self] frac in
                        Task { @MainActor in
                            if let self, self.isCurrent941(f.id, gen), self.progress[f.id] != nil { self.progress[f.id] = frac }
                        }
                    }
                    strmContentType941 = ct941
                    try? FileManager.default.removeItem(at: dest)
                    try FileManager.default.moveItem(at: tmp, to: dest)
                }
            }
            // 941 .strm 真地址无扩展名也可能是 HLS/DASH/登录页（HTTP/本机文件都验）：
            // 按 Content-Type + 文件头验，流媒体/网页拒绝不假装离线下载
            if strmURL933 != nil, let why941 = Self.strmStreamReject941(contentType: strmContentType941, file: dest) {
                throw AppError.message(why941)
            }
            try Task.checkCancellation()
            let attrs = try? FileManager.default.attributesOfItem(atPath: dest.path)
            let size = (attrs?[.size] as? NSNumber)?.int64Value ?? 0
            // 933 空文件不记成已下载（假成功）
            guard size > 0 else { throw AppError.message("下载到的文件是空的") }
            // 941 取消后重下：旧任务即使下完也不写记录/提示（文件清掉），新代说了算
            guard isCurrent941(f.id, gen) else {
                try? FileManager.default.removeItem(at: dest)
                return
            }
            records[f.id] = DownloadRecord(id: f.id, name: f.file.name, title: title, relPath: String(rel), size: size)
            persist()
            if lastErrorFileId933 == f.id { lastError = nil; lastErrorFileId933 = nil }
            lastNotice933 = "下载完成：\(title)"
            lastNoticeFileId933 = f.id
        } catch {
            try? FileManager.default.removeItem(at: dest)
            if isCurrent941(f.id, gen), !(error is CancellationError) && !Task.isCancelled {
                lastError = "\(f.file.name) 下载失败：\(error.localizedDescription)"
                lastErrorFileId933 = f.id
            }
        }
        if isCurrent941(f.id, gen) { progress[f.id] = nil }
    }
}

extension DownloadStore {
    /// 941 .strm 下载内容校验：Content-Type 或文件头是 HLS/DASH 播放列表、
    /// 网页（登录页/错误页）就拒绝，返回原因；真媒体文件返回 nil。
    /// 只验头部 1KB，媒体容器头（ftyp/EBML/RIFF 等）不会误判。
    nonisolated static func strmStreamReject941(contentType: String?, file: URL) -> String? {
        let ct = (contentType ?? "").lowercased()
        if ct.contains("mpegurl") || ct.contains("dash+xml") {
            return "该 .strm 是流媒体地址，不能离线下载，只能在线播放"
        }
        if ct.contains("text/html") {
            return "该 .strm 指向的是网页（可能是登录页），不能离线下载"
        }
        guard let fh = try? FileHandle(forReadingFrom: file) else { return nil }
        defer { try? fh.close() }
        let head = (try? fh.read(upToCount: 1024)) ?? Data()
        let text = String(decoding: head, as: UTF8.self)
            .trimmingCharacters(in: .whitespacesAndNewlines)
        let lower = text.lowercased()
        if text.hasPrefix("#EXTM3U") || lower.contains("<mpd") {
            return "该 .strm 是流媒体地址，不能离线下载，只能在线播放"
        }
        if lower.hasPrefix("<!doctype html") || lower.hasPrefix("<html") {
            return "该 .strm 指向的是网页（可能是登录页），不能离线下载"
        }
        return nil
    }
}

/// URLSession download with progress; cancels with the surrounding Task.
enum HTTPDownloader {
    final class Delegate: NSObject, URLSessionDownloadDelegate {
        let onProgress: (Double) -> Void
        var cont: CheckedContinuation<(URL, String?), Error>?
        init(_ p: @escaping (Double) -> Void) { onProgress = p }
        func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64, totalBytesWritten w: Int64, totalBytesExpectedToWrite t: Int64) {
            if t > 0 { onProgress(Double(w) / Double(t)) }
        }
        func urlSession(_ s: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {
            if let code = (downloadTask.response as? HTTPURLResponse)?.statusCode, code >= 400 {
                cont?.resume(throwing: AppError.message("HTTP \(code)")); cont = nil; return
            }
            let keep = FileManager.default.temporaryDirectory.appendingPathComponent(UUID().uuidString)
            let ct941 = (downloadTask.response as? HTTPURLResponse)?.value(forHTTPHeaderField: "Content-Type")
                ?? downloadTask.response?.mimeType
            do { try FileManager.default.moveItem(at: location, to: keep); cont?.resume(returning: (keep, ct941)) }
            catch { cont?.resume(throwing: error) }
            cont = nil
        }
        func urlSession(_ s: URLSession, task: URLSessionTask, didCompleteWithError error: Error?) {
            if let error { cont?.resume(throwing: error); cont = nil }
        }
    }

    static func download(_ req: URLRequest, progress: @escaping (Double) -> Void) async throws -> (URL, String?) {
        let d = Delegate(progress)
        let cfg = URLSessionConfiguration.default
        cfg.timeoutIntervalForRequest = 60
        let session = URLSession(configuration: cfg, delegate: d, delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }
        let task = session.downloadTask(with: req)
        return try await withTaskCancellationHandler {
            try await withCheckedThrowingContinuation { c in
                d.cont = c
                task.resume()
            }
        } onCancel: { task.cancel() }
    }
}

extension SMBProvider {
    func download(_ file: RemoteFile, to dest: URL, progress: @escaping (Double) -> Void) async throws {
        let comps = file.path.split(separator: "/").map(String.init)
        let shareName = comps.first ?? ""
        let sub = comps.dropFirst().joined(separator: "/")
        let m = try await connectShareForDownload(shareName)
        try await m.downloadItem(atPath: sub, to: dest, progress: { done, total in
            if total > 0 { progress(Double(done) / Double(total)) }
            return !Task.isCancelled
        })
    }
}

// MARK: - 下载管理

// 702 下载管理（按用户 SwiftUI，背景随主页 videoHomeBackdrop685，真实 DownloadStore 全保留）
struct DownloadsView: View {
    @ObservedObject private var dl = DownloadStore.shared
    @Environment(\.dismiss) private var dismiss
    // record/progress key（LibraryFile.id）→ 海报与季集，真实片库反查
    @State private var meta702: [String: (poster: URL?, label: String)] = [:]

    private let cardFill702 = Color(white: 0.96)   // 758 白底浅灰卡
    private var records702: [DownloadRecord] { dl.records.values.sorted { $0.at > $1.at } }
    private var freeBytes702: Int64 {
        let v = try? URL(fileURLWithPath: NSHomeDirectory())
            .resourceValues(forKeys: [.volumeAvailableCapacityForImportantUsageKey])
        return v?.volumeAvailableCapacityForImportantUsage ?? 0
    }
    private func fmt702(_ b: Int64) -> String { ByteCountFormatter.string(fromByteCount: b, countStyle: .file) }

    var body: some View {
        ZStack(alignment: .top) {   // 978 封顶列居中，返回钮随列左对齐
            List {
                Text("下载管理")
                    .font(.system(size: SettingsMetrics.pageTitleSize, weight: .semibold))
                    .foregroundStyle(.primary)
                    .frame(maxWidth: .infinity)
                    .frame(height: 56)
                    .padding(.top, 8)
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets())

                // 存储占用
                Section {
                    VStack(alignment: .leading, spacing: 10) {
                        HStack {
                            Text("已下载").font(.system(size: 17)).foregroundStyle(.primary)
                            Spacer()
                            Text(fmt702(dl.totalBytes))
                                .font(.system(size: 17).monospacedDigit())
                                .foregroundStyle(.primary.opacity(0.6))
                        }
                        ProgressView(value: Double(dl.totalBytes),
                                     total: Double(max(dl.totalBytes + freeBytes702, 1)))
                            .tint(.green)
                        Text("\(UIDevice.current.model) 可用 \(fmt702(freeBytes702))")
                            .font(.system(size: 13))
                            .foregroundStyle(.primary.opacity(0.45))
                            .frame(maxWidth: .infinity)
                    }
                    .padding(.vertical, 6)
                    .listRowBackground(cardFill702)
                }

                if let err = dl.lastError {
                    Section {
                        Text(err).font(.system(size: 13)).foregroundStyle(.red)
                            .listRowBackground(cardFill702)
                            .onTapGesture { dl.lastError = nil; dl.lastErrorFileId933 = nil }
                    }
                }
                if let note933 = dl.lastNotice933 {
                    Section {
                        Text(note933).font(.system(size: 13)).foregroundStyle(.green)
                            .listRowBackground(cardFill702)
                            .onTapGesture { dl.lastNotice933 = nil; dl.lastNoticeFileId933 = nil }
                    }
                }

                // 下载中（真实 progress，左滑或点叉取消）
                if !dl.progress.isEmpty {
                    Section {
                        ForEach(Array(dl.progress.keys).sorted(), id: \.self) { k in
                            HStack(spacing: 12) {
                                poster702(k, title: meta702[k]?.label ?? "下载中")
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(meta702[k]?.label ?? "正在下载")
                                        .font(.system(size: 16, weight: .medium))
                                        .foregroundStyle(.primary).lineLimit(1)
                                    // 933 排队中明说，不显 0% 假装在下
                                    if dl.queuedIds933.contains(k) {
                                        Text("排队中，前面还有下载在进行")
                                            .font(.system(size: 12)).foregroundStyle(.primary.opacity(0.5))
                                    } else {
                                        ProgressView(value: dl.progress[k] ?? 0).tint(.green)
                                    }
                                }
                                Spacer(minLength: 8)
                                Text(dl.queuedIds933.contains(k) ? "排队中" : "\(Int((dl.progress[k] ?? 0) * 100))%")
                                    .font(.system(size: 14).monospacedDigit())
                                    .foregroundStyle(.primary.opacity(0.5))
                                Button(role: .destructive) { dl.cancel(k) } label: {
                                    Image(systemName: "xmark.circle.fill")
                                        .foregroundStyle(.primary.opacity(0.5))
                                }
                                .buttonStyle(.borderless)
                                .accessibilityLabel("取消下载")
                                .hit44(10)
                            }
                            .padding(.vertical, 4)
                            .swipeActions {
                                Button("取消", role: .destructive) { dl.cancel(k) }
                            }
                        }
                        .listRowBackground(cardFill702)
                        .listRowSeparatorTint(.black.opacity(0.08))
                    } header: {
                        Text("下载中").foregroundStyle(.primary.opacity(0.55))
                    }
                }

                // 已下载列表 / 空状态
                if records702.isEmpty && dl.progress.isEmpty {
                    Section {
                        EmptyStateCard701(systemImage: "arrow.down.circle",
                                          title: "还没有下载",
                                          message: "在影片详情页点「下载」，离线也能播放")
                            .padding(.horizontal, -16)
                            .listRowInsets(EdgeInsets())
                            .listRowBackground(Color.clear)
                            .listRowSeparator(.hidden)
                    } footer: { footer702 }
                } else if !records702.isEmpty {
                    Section {
                        ForEach(records702) { r in
                            HStack(spacing: 12) {
                                poster702(r.id, title: r.title)
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(r.title)
                                        .font(.system(size: 16, weight: .medium))
                                        .foregroundStyle(.primary).lineLimit(1)
                                    Text(subtitle702(r))
                                        .font(.system(size: 13))
                                        .foregroundStyle(.primary.opacity(0.5))
                                        .lineLimit(1)
                                }
                                Spacer(minLength: 8)
                                Text(fmt702(r.size))
                                    .font(.system(size: 14).monospacedDigit())
                                    .foregroundStyle(.primary.opacity(0.5))
                            }
                            .padding(.vertical, 4)
                        }
                        .onDelete { idx in idx.map { records702[$0].id }.forEach { dl.delete($0) } }
                        .listRowBackground(cardFill702)
                        .listRowSeparatorTint(.black.opacity(0.08))
                    } header: {
                        Text("已下载 · \(records702.count) 个").foregroundStyle(.primary.opacity(0.55))
                    } footer: { footer702 }
                }

                Color.clear.frame(height: SettingsMetrics.bottomInset)   // 822 末行避迷你条+底栏（原100不够）
                    .listRowBackground(Color.clear)
                    .listRowSeparator(.hidden)
                    .listRowInsets(EdgeInsets())
            }
            .listStyle(.insetGrouped)
            .scrollContentBackground(.hidden)
            .scrollIndicators(.hidden)
            .environment(\.defaultMinListRowHeight, 56)
            .frame(maxWidth: Device.isPad ? 800 : .infinity)   // 978 iPad 下载管理封顶800居中，手机不变
            .frame(maxWidth: .infinity)
            .mask(
                VStack(spacing: 0) {
                    LinearGradient(colors: [.clear, .black], startPoint: .top, endPoint: .bottom)
                        .frame(height: 40)
                    Color.black
                }
            )

            HStack {
                Button { dismiss() } label: {
                    Image(systemName: "chevron.left")
                        .font(.system(size: 17, weight: .semibold))   // 978 返回钮统一44（同 SettingsPage 壳，原56）
                        .foregroundStyle(.primary)
                        .frame(width: Device.isPad ? 44 : 56, height: Device.isPad ? 44 : 56)   // 978 iPad 统一44；983 手机恢复原56
                        .glass(in: Circle(), interactive: true)
                        .contentShape(Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("返回")
                Spacer(minLength: 0)
            }
            .padding(.leading, 16)
            .padding(.top, 8)
            .frame(maxWidth: Device.isPad ? 800 : .infinity)   // 978 返回钮随800列左对齐
        }
        .toolbar(.hidden, for: .navigationBar)
        .navigationBarBackButtonHidden(true)
        .videoHomeBackdrop685()
        .dynamicTypeSize(.large)   // 822 字号锁定（下载管理未走 SettingsPage 壳）
        .animation(.easeInOut(duration: 0.25), value: records702.isEmpty && dl.progress.isEmpty)
        .task(id: Array(dl.records.keys).sorted() + Array(dl.progress.keys).sorted()) { buildMeta702() }
    }

    private var footer702: some View {
        Text("播放进度和在线播放共用。左滑可删除。")
            .font(.system(size: 13))
            .foregroundStyle(.primary.opacity(0.45))
    }

    private func poster702(_ id: String, title: String) -> some View {
        PosterImage(url: meta702[id]?.poster, title: title)
            .frame(width: 44, height: 64)
            .clipShape(RoundedRectangle(cornerRadius: 8, style: .continuous))
    }

    private func subtitle702(_ r: DownloadRecord) -> String {
        if let label = meta702[r.id]?.label, label != r.title { return label }
        return r.name
    }

    private func buildMeta702() {
        let wanted = Set(dl.records.keys).union(dl.progress.keys)
        guard !wanted.isEmpty else { meta702 = [:]; return }
        var out: [String: (poster: URL?, label: String)] = [:]
        for item in LibraryStore.shared.items {
            for f in item.files where wanted.contains(f.id) {
                var label = item.title
                if let s = f.season, let e = f.episode {
                    label = String(format: "S%02dE%02d · %@", s, e, f.episodeTitle ?? item.title)
                }
                out[f.id] = (itemArtURL1031(item), label)
            }
            if out.count == wanted.count { break }
        }
        meta702 = out
    }
}

// MARK: - 编辑信息

struct EditInfoView: View {
    let item: LibraryItem
    /// set when opened from one 版本's long-press: the match applies to that file only, which leaves this item
    var splitFileId: String? = nil
    @EnvironmentObject var library: LibraryStore
    @Environment(\.dismiss) private var dismiss
    @State private var query = ""
    @State private var tv = false
    @State private var results: [TMDBMatch] = []
    @State private var selected: Int?          // tmdb id; -1 = 原文件数据
    @State private var loading = false
    @State private var showRules = false
    @State private var saving = false
    @State private var pickSeason = 1
    @State private var pickEpisode = 1
    @State private var seasonCount: [Int: Int] = [:]     // tmdb id → 季数
    @State private var episodeCount: [String: Int] = [:]  // "id|季" → 集数
    @State private var pickerFor: NumberPick?
    enum NumberPick: Identifiable {
        case season(Int, Int), episode(Int, Int)            // (tmdb id, 总数)
        var id: String { switch self { case .season(let a, _): "s\(a)"; case .episode(let a, _): "e\(a)" } }
    }

    var body: some View {
        NavigationStack {
            ScrollView {
                VStack(spacing: 14) {
                    Text(item.files.first.map { $0.file.path.isEmpty ? $0.file.name : $0.file.path } ?? "")
                        .font(.footnote).foregroundStyle(.secondary).multilineTextAlignment(.center)
                        .padding(.horizontal, 8)
                    HStack(spacing: 10) {
                        HStack {
                            TextField("片名", text: $query).tint(.textSelection833).submitLabel(.search).onSubmit { Task { await search() } }
                            if !query.isEmpty {
                                Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(.secondary) }.accessibilityLabel("清除搜索").hit44(8)
                            }
                        }
                        .padding(.horizontal, 12).frame(height: 44)
                        .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
                        // 1.23.100：改成直接切换，不走菜单（菜单冻结导致选了仍显示旧类型）
                        Button { tv.toggle(); results = []; Task { await search() } } label: {
                            HStack(spacing: 4) { Image(systemName: tv ? "tv" : "film"); Text(tv ? "电视剧" : "电影") }
                                .font(.subheadline.weight(.semibold)).foregroundStyle(.green)
                                .padding(.horizontal, 10).frame(height: 44)
                                .background(Color.secondary.opacity(0.15), in: RoundedRectangle(cornerRadius: 10))
                        }.fixedSize()
                    }
                    choice(id: -1) {
                        VStack(alignment: .leading, spacing: 6) {
                            Text("使用原文件数据").font(.body).frame(maxWidth: .infinity, alignment: .leading).padding(.vertical, 14)
                            if selected == -1 { confirmRow }   // 1.23.156 确认放在卡片里，去掉底部保存
                        }
                    }
                    if loading { ProgressView().padding() }
                    ForEach(results, id: \.id) { m in
                        choice(id: m.id) {
                            HStack(alignment: .top, spacing: 12) {
                                PosterImage(url: Device.isPad ? m.backdrop : m.poster, title: m.title)
                                    .frame(width: 70, height: 104)
                                    .clipShape(RoundedRectangle(cornerRadius: 6))
                                VStack(alignment: .leading, spacing: 6) {
                                    HStack(spacing: 6) {
                                        Image(systemName: m.kind == "tv" ? "tv" : "film").foregroundStyle(.green)
                                        Text(m.title).font(.headline).lineLimit(2)
                                    }
                                    if let d = m.date ?? m.year.map(String.init) { Text(d).font(.subheadline).foregroundStyle(.secondary) }
                                    if let o = m.overview, !o.isEmpty { Text(o).font(.caption).foregroundStyle(.secondary).lineLimit(3) }
                                    if m.kind == "tv" && selected == m.id { episodeRow(m) }
                                    if m.kind != "tv" && selected == m.id { confirmRow }
                                }
                                .frame(maxWidth: .infinity, alignment: .leading)
                            }
                        }
                    }
                    if !loading && results.isEmpty && !query.isEmpty {
                        Text(AppSettings.shared.tmdbKey.isEmpty ? "请先在设置里填写 TMDB API Key" : "没有找到，换个名字或切换电影/电视剧试试")
                            .font(.footnote).foregroundStyle(.secondary).padding(.top, 8)
                    }
                }
                .padding(16)
            }
            .scrollDismissesKeyboard(.interactively)
            .tapBlankDismissKeyboard801()   // 801 点空白收键盘
            .whitePage758()   // 758 编辑信息白底
            .presentationBackground { Color.white }   // 758 sheet 呈现底白
            .navigationTitle("编辑信息")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button { dismiss() } label: { Image(systemName: "xmark") }.accessibilityLabel("关闭") }
                ToolbarItem(placement: .primaryAction) { Button("命名规则") { showRules = true } }
            }
            .sheet(isPresented: $showRules) { NamingRulesView().sheetSize623(.fixed) } // 608 无档位短列表补三分之一可上拉
            .sheet(item: $pickerFor) { p in
                switch p {
                case .season(let id, let n):   // 1.23.175 只有 TMDB 真有特别篇（第 0 季有集）才列出
                    NumberGridPicker(title: "选择季", unit: "季", count: n, current: pickSeason, from: hasSpecials(id) ? 0 : 1) { v in
                        pickSeason = v; pickEpisode = 1; Task { await loadEpisodes(id, v) }
                    }
                case .episode(_, let n):
                    NumberGridPicker(title: "选择集", unit: "集", count: n, current: pickEpisode) { v in pickEpisode = v }
                }
            }
            .task {
                if let fid = splitFileId, let f = item.files.first(where: { $0.id == fid }) {
                    let p = NameParser.parse(f.file.name, parents: [])
                    query = p.title.isEmpty ? item.title : p.title + (p.year.map { " \($0)" } ?? "")
                } else {
                    query = item.title
                }
                tv = item.isTV
                selected = item.tmdbId ?? (library.overrides[item.id] != nil ? -1 : nil)
                let o = library.overrides[item.id]
                let f = item.files.first
                let s0 = o?.season ?? f?.season ?? 1
                pickSeason = s0 == 0 ? 1 : s0      // 1.23.175 默认不选特别篇
                pickEpisode = o?.episode ?? f?.episode ?? 1
                await search()
            }
        }
    }

    private func save() {
        guard !saving else { return }
        saving = true
        Task {
            let m = selected == -1 ? nil : results.first { $0.id == selected }
            // a different film picked for one version: that file becomes its own item (it was merged in only
            // because it had matched the same TMDB id), instead of renaming the whole page
            var target = item.id
            if let fid = splitFileId, item.files.count > 1, m?.id != item.tmdbId, let nid = library.splitVersion(item.id, fileId: fid) {
                target = nid
            }
            if let m, m.kind == "tv" {
                await library.applyMatch(target, m, season: pickSeason, episode: pickEpisode)
            } else {
                await library.applyMatch(target, m)
            }
            dismiss()
        }
    }

    /// 剧集结果：第几季 / 第几集 / 确认
    @ViewBuilder private func episodeRow(_ m: TMDBMatch) -> some View {
        let seasons = max(seasonCount[m.id] ?? 0, pickSeason, 1)
        let eps = max(episodeCount["\(m.id)|\(pickSeason)"] ?? 0, pickEpisode, 1)
        HStack(spacing: 8) {
            Button { pickerFor = .season(m.id, seasons) } label: { chip(pickSeason == 0 ? "特别篇" : "第\(pickSeason)季") }
            Button { pickerFor = .episode(m.id, eps) } label: { chip("第\(pickEpisode)集") }
            Button { save() } label: { chip(saving ? "保存中" : "确认") }
                .disabled(saving)
        }
        .padding(.top, 4)
        .task(id: m.id) {
            if seasonCount[m.id] == nil, let d = await TMDB.details(id: m.id, tv: true) { seasonCount[m.id] = d.seasonCount ?? 1 }
            await loadEpisodes(m.id, 0)
            if pickSeason == 0 && !hasSpecials(m.id) { pickSeason = 1 }
            await loadEpisodes(m.id, pickSeason)
        }
    }
    private func hasSpecials(_ id: Int) -> Bool { (episodeCount["\(id)|0"] ?? 0) > 0 }

    private func loadEpisodes(_ id: Int, _ sn: Int) async {
        let key = "\(id)|\(sn)"
        guard episodeCount[key] == nil else { return }
        let e = await TMDB.season(tvId: id, season: sn)
        episodeCount[key] = e.keys.max() ?? 0
    }

    /// 1.23.156 电影 / 原文件数据：卡片内确认
    private var confirmRow: some View {
        Button { save() } label: { chip(saving ? "保存中" : "确认") }
            .disabled(saving).padding(.top, 4)
    }

    private func chip(_ t: String) -> some View {
        Text(t).font(.subheadline.weight(.medium)).foregroundStyle(.white)   // 758 绿钮白字保留
            .lineLimit(1).minimumScaleFactor(0.8)
            .frame(maxWidth: .infinity).frame(height: 32)
            .background(Color.green, in: RoundedRectangle(cornerRadius: 6))
    }

    private func choice<C: View>(id: Int, @ViewBuilder _ content: () -> C) -> some View {
        HStack(spacing: 10) {
            content()
            Image(systemName: selected == id ? "checkmark.circle.fill" : "circle")
                .font(.title2).foregroundStyle(selected == id ? .green : .secondary)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 14).strokeBorder(selected == id ? Color.green : Color.secondary.opacity(0.3), lineWidth: selected == id ? 2 : 1))
        .contentShape(Rectangle())
        .onTapGesture { selected = (selected == id ? nil : id) }   // 1.23.155 再点一次取消选择     // not a Button, so the 季/集/确认 controls inside stay tappable
    }

    private func search() async {
        let q = query.trimmed
        guard !q.isEmpty else { results = []; return }
        loading = true
        let wantTV = tv
        var r: [TMDBMatch] = []
        if let tid = TMDB.idInPath(q), let m = await TMDB.byId(tid, tv: wantTV) { r = [m] }
        else { r = await TMDB.searchList(q, tv: wantTV) }
        guard wantTV == tv else { return }            // 切了类型，旧结果作废
        r = r.filter { ($0.kind == "tv") == wantTV }
        // keep the current match on top
        if let cur = item.tmdbId, let i = r.firstIndex(where: { $0.id == cur }), i > 0 { r.insert(r.remove(at: i), at: 0) }
        results = r
        loading = false
    }
}

/// 第几季 / 第几集 选择：独立的数字网格（长剧几百集也不会跳回顶部）
struct NumberGridPicker: View {
    let title: String
    let unit: String
    let count: Int
    let current: Int
    var from: Int = 1
    let onPick: (Int) -> Void
    @Environment(\.dismiss) private var dismiss
    private let cols = [GridItem(.adaptive(minimum: 58), spacing: 8)]
    /// 605 初始档按行数解析算高: 列数随屏宽(440宽6列/393宽5列, iPad 表单宽不准但网格可滚动兜底),
    /// 高=导航栏44+上下边距32+行高44/行距8+底部20, 封顶屏高/3, 保留 large 上拉
    private var detentH605: CGFloat {
        let items = max(count, 1) - from + 1
        let colCount = max(1, Int((Device.windowSize.width - 32 + 8) / 66))
        let rows = (items + colCount - 1) / colCount
        let h = 44 + 32 + CGFloat(rows) * 44 + CGFloat(max(rows - 1, 0)) * 8 + 20
        return min(h, Device.windowSize.height / 3)
    }
    var body: some View {
        NavigationStack {
            ScrollViewReader { proxy in
                ScrollView {
                    LazyVGrid(columns: cols, spacing: 8) {
                        ForEach(from...max(count, 1), id: \.self) { n in
                            Button { onPick(n); dismiss() } label: {
                                Text(n == 0 && unit == "季" ? "特别篇" : "\(n)").lineLimit(1).minimumScaleFactor(0.7).font(.body.monospacedDigit().weight(n == current ? .bold : .regular))
                                    .frame(maxWidth: .infinity).frame(height: 44)
                                    .foregroundStyle(n == current ? .white : .primary)
                                    .background(n == current ? Color.green : SourceInk759.card, in: RoundedRectangle(cornerRadius: 8))   // 白底未选格浅灰卡
                            }
                            .buttonStyle(.plain).id(n)
                        }
                    }
                    .padding(16)
                }
                .onAppear { proxy.scrollTo(current, anchor: .center) }
            }
            .whitePage758()   // 选季/选集改白底（原随影视主页海报底）
            .navigationTitle(title + " · 共 \(max(count, 1)) " + unit)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } } }
        }
        .sheetSize623(.fixed)   // 623 含导航栈/列表归fixed   // 605 选季1行约140不再空190
        .presentationBackground(.white)   // sheet 呈现底白
    }
}

struct NamingRulesView: View {
    @Environment(\.dismiss) private var dismiss
    var body: some View {
        NavigationStack {
            List { Group {
                Section("电影") {
                    rule("电影/黎明到来的那一天 (2021)/黎明到来的那一天 (2021).mkv")
                    rule("电影/Inception (2010) 2160p.mkv")
                }
                Section("电视剧") {
                    rule("剧集/漫长的季节 (2023)/Season 01/漫长的季节 S01E01.mkv")
                    rule("剧集/漫长的季节/第1季/第01集.mp4")
                }
                Section("指定 TMDB 编号（最准）") {
                    rule("黎明到来的那一天 (2021) [tmdbid=839490]/…mkv")
                    Text("文件名或任一上级文件夹里写 [tmdbid=数字]、{tmdb-数字} 都可以，扫描时直接按编号匹配，不再按名字搜索。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
                Section("会被跳过") {
                    Text("以 . @ # $ 开头的文件夹、Sample / Extras / 回收站等文件夹，以及文件名含 sample 的视频。蓝光 BDMV、DVD VIDEO_TS 文件夹算一部影片。")
                        .font(.footnote).foregroundStyle(.secondary)
                }
            }.glassRows() }.videoHomeBackdrop685()   // 689 命名规则背景随影视主页（686 漏网）
            .presentationBackground { Color.white }   // 758 命名规则呈现底白
            .navigationTitle("命名规则")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar { ToolbarItem(placement: .confirmationAction) { Button("完成") { dismiss() } } }
        }
    }
    private func rule(_ s: String) -> some View {
        Text(s).font(.footnote.monospaced())
    }
}
