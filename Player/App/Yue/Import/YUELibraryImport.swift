// 统一导入入口（改编自「书斋」BookImporter，合并进「阅」2026-12-13）
// 「文件」多选、iPad 拖拽、「用阅打开」/共享、Wi‑Fi 传书 都走 Library.importBooks(_:)
import Foundation
import CryptoKit

extension Notification.Name {
    /// 导入完成。userInfo："message": String, "titles": [String]
    static let yueDidImport = Notification.Name("yueDidImport")
}

/// 复制到临时目录后的待解析文件
struct YUEStagedImport: Sendable {
    let url: URL
    let name: String
    let key: String
}

/// 881 并发导入去重：同一书库正在解析的 sourceKey（name|size）集合。
/// YUELibrary 是 @MainActor，集合只在主线程读写；扩展不能加存储属性，故放文件级。
@MainActor private var yueImportInFlight881: [ObjectIdentifier: Set<String>] = [:]

extension YUELibrary {
    /// 支持 txt / epub / pdf（与 BookFormat(fileExtension:) 一致）
    nonisolated static func isSupported(_ url: URL) -> Bool {
        YUEBookFormat(fileExtension: url.pathExtension) != nil
    }

    /// 统一导入：立即返回。C路859 复制也移后台（原同步 stage 在主线程复制大文件冻界面）：
    /// 先把 importingCount 顶上显进度，安全作用域在后台复制期间逐个开/关，
    /// 后台解析，主线程写入书库。同名同大小的文件视为重复，跳过。
    /// 881 completion 版（分工A按此签名调用）：全部处理完回调一次结果字符串，
    /// 成功书名 / 跳过重复（含文件名）/ 失败（含文件名+原因）都在里面；空输入也回调。回调在主线程。
    func importBooks(_ urls: [URL], completion: ((String) -> Void)? = nil) {
        let supported = urls.filter { Self.isSupported($0) }
        var failures: [String] = urls.filter { !Self.isSupported($0) }
            .map { "\($0.lastPathComponent)：不支持的格式（仅 txt / epub / pdf）" }
        guard !supported.isEmpty || !failures.isEmpty else {
            completion?("没有可导入的文件")
            return
        }
        importingCount += supported.count   // 进度先行：复制+解析全程 importingCount>0
        // 937 分享/「用 Hark 打开」导入也要有即时提示：先报正在导入，完成再报结果（importSeq 驱动弹窗）
        lastImportMessage = "正在导入 \(supported.count) 个文件：" + supported.map(\.lastPathComponent).joined(separator: "、")
        importSeq933 += 1

        Task {
            // 后台复制（stage 为 nonisolated，安全作用域在复制线程内开/关）
            let stagedResult: ([YUEStagedImport], [String]) = await Task.detached(priority: .userInitiated) {
                var ok: [YUEStagedImport] = []
                var bad: [String] = []
                for url in supported {
                    do { ok.append(try Self.stage(url)) } catch {
                        bad.append("\(url.lastPathComponent)：\(error.localizedDescription)")
                    }
                }
                return (ok, bad)
            }.value
            let files = stagedResult.0
            failures += stagedResult.1
            // 复制失败的先扣回进度，剩下的在解析循环里逐个扣
            importingCount = max(0, importingCount - stagedResult.1.count)
            let initialFailures = failures
            if files.isEmpty {
                lastImportMessage = "失败 \(initialFailures.count) 个：" + initialFailures.joined(separator: "；")
                importSeq933 += 1
                importError = initialFailures.joined(separator: "\n")
                NotificationCenter.default.post(name: .yueDidImport, object: nil,
                                                userInfo: ["message": lastImportMessage ?? "", "titles": [String]()])
                completion?(lastImportMessage ?? "")
                return
            }
            // 937 去重按内容哈希（sourceKey 第三段）；旧书只有「文件名|大小」时不再误判同名同大小的新书为重复
            func hashPart937(_ key: String?) -> String? {
                guard let key else { return nil }
                let parts = key.split(separator: "|")
                return parts.count >= 3 ? String(parts[2]) : nil
            }
            var seenHashes937 = Set(books.compactMap { hashPart937($0.sourceKey) })
            var seen = Set(books.compactMap(\.sourceKey))
            var titles: [String] = []
            var importedIDs: [UUID] = []
            var skipped: [String] = []
            var fails = initialFailures
            let oid881 = ObjectIdentifier(self)
            for file in files {
                var claimed881: String? = nil
                defer {
                    importingCount = max(0, importingCount - 1)
                    try? FileManager.default.removeItem(at: file.url.deletingLastPathComponent())
                    if let k = claimed881 {
                        yueImportInFlight881[oid881]?.remove(k)
                        if yueImportInFlight881[oid881]?.isEmpty == true { yueImportInFlight881[oid881] = nil }
                    }
                }
                // 937 同内容（哈希相同）才算重复，哪怕改了文件名；同名同大小内容不同照常导入
                let fileHash937 = hashPart937(file.key)
                if let h = fileHash937, seenHashes937.contains(h)
                    || books.contains(where: { hashPart937($0.sourceKey) == h }) {
                    skipped.append(file.name + "（与已导入的书内容相同）"); continue
                }
                if fileHash937 == nil, seen.contains(file.key) {   // 哈希算不出时才退回旧键
                    skipped.append(file.name); continue
                }
                // 881 并发导同一本书：另一批正在解析同 sourceKey 时跳过，不重复入库
                if yueImportInFlight881[oid881]?.contains(file.key) == true {
                    skipped.append(file.name + "（正在导入）")
                    continue
                }
                yueImportInFlight881[oid881, default: []].insert(file.key)
                claimed881 = file.key
                let id = UUID()
                let src = file.url
                let key = file.key
                do {
                    let book = try await Task.detached(priority: .userInitiated) {
                        try YUEBookParser.makeBook(id: id, from: src, sourceKey: key)
                    }.value
                    books.insert(book, at: 0)
                    titles.append(book.title)
                    importedIDs.append(book.id)
                    seen.insert(key)
                    if let h = hashPart937(key) { seenHashes937.insert(h) }
                } catch {
                    YUEFileLocations.removeBookFiles(for: id)
                    fails.append("\(file.name)：\(error.localizedDescription)")
                }
            }
            if !titles.isEmpty { flushSave937() }   // 937 导入入库立即落盘，不等防抖
            // 封面与简介（2026-12-13）：缺封面图或缺简介的书，后台联网补全
            fetchMissingMetadata(for: importedIDs)

            var parts: [String] = []
            if !titles.isEmpty { parts.append("导入成功 \(titles.count) 本：" + titles.joined(separator: "、")) }
            if !skipped.isEmpty { parts.append("跳过重复 \(skipped.count) 本：" + skipped.joined(separator: "、")) }
            if !fails.isEmpty { parts.append("失败 \(fails.count) 个：" + fails.joined(separator: "；")) }
            let message = parts.isEmpty ? "没有可导入的文件" : parts.joined(separator: "，")
            lastImportMessage = message
            importSeq933 += 1
            if !fails.isEmpty { importError = fails.joined(separator: "\n") }
            NotificationCenter.default.post(name: .yueDidImport, object: nil,
                                            userInfo: ["message": message, "titles": titles])
            completion?(message)
        }
    }

    // MARK: - 导入后自动补全封面与简介（2026-12-13）

    /// 缺封面图（coverFile 为空）或缺简介，且还没自动查过
    static func needsMetadata(_ b: YUEBook) -> Bool {
        guard !b.metadataFetched else { return false }
        let noSummary = (b.summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
        return b.coverFile == nil || noSummary
    }

    /// 后台调用 MetadataFetcher，只填缺的字段（封面、简介、出版社）；每本书只自动查一次（metadataFetched）。
    /// 开关：UserDefaults「autoFetchMetadata」（默认开），书库「+」菜单里可关。
    func fetchMissingMetadata(for ids: [UUID]) {
        guard autoFetchMetadata, !ids.isEmpty else { return }
        let targets = books.filter { ids.contains($0.id) && Self.needsMetadata($0) }
        guard !targets.isEmpty else { return }
        metadataBusy933 += targets.count   // 933 离页也看得到补全进度（频道层提示）
        Task {
            var filled933 = 0
            var netFail937 = 0   // 937 网络失败单独计，不装「没找到」、不标已查
            for target in targets {
                defer { metadataBusy933 = max(0, metadataBusy933 - 1) }
                // 简繁统一（1.23.263）：原书名（译本简介里的「原书名：」）也一起搜/比，作者/译者对得上的优先
                let orig = YUEZhFold.originalTitle(in: target.summary)
                let detailed937 = await YUEMetadataFetcher.searchDetailed933(title: target.title, author: target.author, originalTitle: orig)
                if detailed937.error != nil, detailed937.list.isEmpty { netFail937 += 1; continue }   // 937 断网不标已查，下次还能补
                let candidates = detailed937.list
                let matches = YUEMetadataFetcher.matching(candidates, title: target.title, author: target.author, originalTitle: orig)
                let summary = matches.compactMap(\.summary).first { !$0.isEmpty }
                let publisher = matches.compactMap(\.publisher).first { !$0.isEmpty }

                var stored: YUECoverArt.StoredCover? = nil
                if target.coverFile == nil, let url = matches.compactMap(\.coverURL).first,
                   let data = await YUEMetadataFetcher.downloadImage(url) {
                    let bookID = target.id
                    stored = await Task.detached(priority: .utility) {
                        YUECoverArt.storeNew(data, for: bookID, tag: "net")
                    }.value
                }

                // 等网络期间书可能被删或被编辑：按当前版本只补缺的字段
                guard let i = books.firstIndex(where: { $0.id == target.id }) else {
                    if let stored { try? FileManager.default.removeItem(at: target.directoryURL.appendingPathComponent(stored.file)) }
                    continue
                }
                var b = books[i]
                b.metadataFetched = true
                var applied937 = false   // 937 只数真填进去的：查到但已有/没用上不算补全成功
                if (b.summary ?? "").trimmingCharacters(in: .whitespacesAndNewlines).isEmpty, let summary {
                    b.summary = summary; applied937 = true
                }
                if (b.publisher ?? "").isEmpty, let publisher { b.publisher = publisher; applied937 = true }
                if let stored {
                    if b.coverFile == nil {
                        b.coverFile = stored.file
                        b.coverHex = stored.hex
                        applied937 = true
                    } else {
                        try? FileManager.default.removeItem(at: b.directoryURL.appendingPathComponent(stored.file))
                    }
                }
                if applied937 { filled933 += 1 }
                books[i] = b
                save()
            }
            // 933 补全结果也要有交代（原来查完静默，离页更不知道）
            metadataResult933 = filled933 > 0
                ? "联网补全完成：补了 \(filled933) 本的封面/简介" + (netFail937 > 0 ? "，\(netFail937) 本因网络失败没查成" : "")
                : (netFail937 > 0
                   ? "联网补全失败：网络连不上（\(netFail937) 本没查成），联网后可在编辑信息里再查"
                   : "联网补全没找到匹配信息，可在编辑信息里联网查找")
            metadataSeq933 += 1
        }
    }

    /// 复制到 tmp/Yue/<uuid>/<原文件名>（保留文件名，作为后备书名）。nonisolated 供后台复制。
    nonisolated private static func stage(_ url: URL) throws -> YUEStagedImport {
        let scoped = url.startAccessingSecurityScopedResource()
        defer { if scoped { url.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        let dir = YUEFileLocations.ensure(YUEFileLocations.temp.appendingPathComponent(UUID().uuidString, isDirectory: true))
        let dest = dir.appendingPathComponent(url.lastPathComponent)
        var coordError: NSError?
        var copyError: Error?
        NSFileCoordinator(filePresenter: nil).coordinate(readingItemAt: url, options: .withoutChanges, error: &coordError) { src in
            do { try fm.copyItem(at: src, to: dest) } catch { copyError = error }
        }
        if let e = coordError ?? copyError {
            try? fm.removeItem(at: dir)
            throw e
        }
        let size = YUEFileLocations.fileSize(dest)
        if isDisposable(url) { try? fm.removeItem(at: url) }
        // 937 空文件直接拒绝并明说，不再导入一本空书
        guard size > 0 else {
            try? fm.removeItem(at: dir)
            throw NSError(domain: "YUEImport937", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "文件是空的（0 字节），没有可导入的内容"])
        }
        // 937 内容哈希进 sourceKey：同名同大小不同内容不再误判重复（流式算，不整本读内存）
        let hash937 = Self.contentHash937(dest)
        let key = "\(url.lastPathComponent.lowercased())|\(size)" + (hash937.map { "|\($0)" } ?? "")
        return YUEStagedImport(url: dest, name: url.lastPathComponent, key: key)
    }

    /// 937 文件内容 SHA256 前 16 位十六进制（流式分块）
    nonisolated private static func contentHash937(_ url: URL) -> String? {
        guard let h = try? FileHandle(forReadingFrom: url) else { return nil }
        defer { try? h.close() }
        var hasher = SHA256()
        while true {
            let chunk = h.readData(ofLength: 1024 * 1024)
            if chunk.isEmpty { break }
            hasher.update(data: chunk)
        }
        return hasher.finalize().prefix(8).map { String(format: "%02x", $0) }.joined()
    }

    /// 系统 Inbox 拷贝（旧式「用阅打开」）与本 App 临时文件，导入后删除
    nonisolated private static func isDisposable(_ url: URL) -> Bool {
        let path = url.resolvingSymlinksInPath().path
        let tmp = YUEFileLocations.temp.resolvingSymlinksInPath().path
        return path.contains("/Documents/Inbox/") || path.hasPrefix(tmp)
    }
}
