import SwiftUI

// 墨与纸 · WebDAV 导入
// 支持群晖 / 威联通 / Nextcloud / 坚果云 / Alist 等标准 WebDAV（Basic 认证，建议 https）。
// 浏览目录 → 点漫画文件导入，或「导入此文件夹」把文件夹里的图片导成一本（子文件夹作为分话）。
// 密码存钥匙串，不写进 UserDefaults。

struct DAVServer: Codable, Identifiable, Hashable {
    var id = UUID()
    var name: String
    var url: String
    var user: String
}

struct DAVItem: Identifiable, Hashable {
    var id: String { url.absoluteString }
    let url: URL
    let name: String
    let isDirectory: Bool
    let size: Int64
    var isBook: Bool { !isDirectory && BookFormat.detect(url) != nil }
}

enum DAVError: LocalizedError {
    case badURL, http(Int), unauthorized
    var errorDescription: String? {
        switch self {
        case .badURL: return "服务器地址不对"
        case .unauthorized: return "用户名或密码不对"
        case .http(let c): return "服务器返回 \(c)"
        }
    }
}

struct DAVClient: Sendable {
    let base: URL
    let user: String
    let password: String

    init?(_ server: DAVServer, passwordOverride940: String? = nil) {
        var s = server.url.trimmingCharacters(in: .whitespaces)
        if !s.hasSuffix("/") { s += "/" }
        // 933 只填 https:// 以前也能保存（scheme 对但没主机）；主机名必填且不能是协议词
        guard let u = URL(string: s), ["http", "https"].contains(u.scheme?.lowercased() ?? ""),
              let host = u.host?.lowercased(), !host.isEmpty,
              !["https", "http", "webdav", "dav"].contains(host) else { return nil }
        base = u; user = server.user
        // 940 测试连接用输入框密码，不先写钥匙串（取消不改密码）
        password = passwordOverride940 ?? MYZKeychain.read("dav-\(server.id.uuidString)") ?? ""
    }

    private func request(_ url: URL, method: String = "GET") -> URLRequest {
        var r = URLRequest(url: url)
        r.httpMethod = method
        r.timeoutInterval = 60
        if !user.isEmpty {
            let token = Data("\(user):\(password)".utf8).base64EncodedString()
            r.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        }
        return r
    }

    private func check(_ resp: URLResponse) throws {
        guard let code = (resp as? HTTPURLResponse)?.statusCode else { return }
        if code == 401 || code == 403 { throw DAVError.unauthorized }
        guard (200..<300).contains(code) else { throw DAVError.http(code) }
    }

    func list(_ url: URL) async throws -> [DAVItem] {
        var r = request(url, method: "PROPFIND")
        r.setValue("1", forHTTPHeaderField: "Depth")
        r.setValue("application/xml; charset=utf-8", forHTTPHeaderField: "Content-Type")
        r.httpBody = Data("""
        <?xml version="1.0" encoding="utf-8"?>
        <d:propfind xmlns:d="DAV:"><d:prop><d:resourcetype/><d:getcontentlength/><d:displayname/></d:prop></d:propfind>
        """.utf8)
        let (data, resp) = try await URLSession.shared.data(for: r)
        try check(resp)
        let parser = MultiStatusParser()
        let x = XMLParser(data: data); x.shouldProcessNamespaces = true; x.delegate = parser; x.parse()
        let selfPath = url.standardized.path.trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        return parser.responses.compactMap { r -> DAVItem? in
            guard let u = URL(string: r.href, relativeTo: url)?.absoluteURL else { return nil }
            guard u.standardized.path.trimmingCharacters(in: CharacterSet(charactersIn: "/")) != selfPath else { return nil }
            let name = r.displayName.flatMap { $0.isEmpty ? nil : $0 } ?? (u.lastPathComponent.removingPercentEncoding ?? u.lastPathComponent)
            guard !name.hasPrefix(".") else { return nil }
            return DAVItem(url: u, name: name, isDirectory: r.isCollection, size: r.length)
        }
        .sorted { a, b in
            a.isDirectory != b.isDirectory ? a.isDirectory : a.name.localizedStandardCompare(b.name) == .orderedAscending
        }
    }

    func download(_ url: URL, named name: String, progress: @escaping @Sendable (Double) -> Void) async throws -> URL {
        let watcher = DownloadProgress(progress)
        let (tmp, resp) = try await URLSession.shared.download(for: request(url), delegate: watcher)
        try check(resp)
        let dir = Store.downloads.appendingPathComponent(UUID().uuidString, isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let to = dir.appendingPathComponent(name)
        try FileManager.default.moveItem(at: tmp, to: to)
        // 940 下载总量上限，超限删临时副本明说
        let dlSize940 = Int64((try? to.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0)
        guard dlSize940 <= Importer.maxTotalBytes940 else {
            try? FileManager.default.removeItem(at: dir)
            throw ImportError.failed("文件过大（超过 2 GB），未导入")
        }
        progress(1)
        return to
    }

    /// 940 递归下载整个文件夹：图片保留子夹结构，深层子夹照扫（超深明说）；
    /// 里面的 cbz/zip/rar/cbr 话解压成子文件夹一起导入，不静默缺话；epub/pdf 明说逐个导入
    func downloadImages(in folder: URL, to dest: URL, progress: @escaping @Sendable (Int, Int) -> Void) async throws {
        var images: [(URL, String, Int64)] = []
        var archives: [(URL, String, Int64)] = []
        var others940: [String] = []
        func walk(_ u: URL, _ rel: String, depth: Int) async throws {
            guard depth <= 12 else {
                throw ImportError.failed("文件夹套得太深（超过 12 层：\(rel)），整夹导入未完成，请到深层文件夹里单独导入")
            }
            for item in try await list(u) {
                if item.isDirectory {
                    try await walk(item.url, rel + item.name + "/", depth: depth + 1)
                } else if imageExtensions.contains(item.url.pathExtension.lowercased()) {
                    images.append((item.url, rel + item.name, item.size))
                } else if ["cbz", "zip", "rar", "cbr"].contains(item.url.pathExtension.lowercased()) {
                    archives.append((item.url, rel + item.name, item.size))
                } else if ["epub", "pdf"].contains(item.url.pathExtension.lowercased()) {
                    others940.append(item.name)
                }
            }
        }
        try await walk(folder, "", depth: 0)
        if !others940.isEmpty {
            throw ImportError.failed("文件夹里有 \(others940.count) 个 EPUB/PDF（\(others940.prefix(3).joined(separator: "、"))），整夹导入不能合并它们，未导入，请逐个点选导入")
        }
        guard !images.isEmpty || !archives.isEmpty else { throw ImportError.noImages }
        try Importer.checkCaps940(count: images.count + archives.count,
                                  sizes: (images + archives).map { $0.2 }, what: "WebDAV 文件夹")
        let total940 = images.count + archives.count
        var done940 = 0
        for f in images {
            let (data, resp) = try await URLSession.shared.data(for: request(f.0))
            try check(resp)
            guard Int64(data.count) <= Importer.maxEntryBytes940 else {
                throw ImportError.failed("图片过大（\(f.1)），整夹导入未完成")
            }
            let to = dest.appendingPathComponent(f.1)
            try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: to)
            done940 += 1
            progress(done940, total940)
        }
        for f in archives {
            let local = try await download(f.0, named: (f.1 as NSString).lastPathComponent) { _ in }
            defer { try? FileManager.default.removeItem(at: local.deletingLastPathComponent()) }
            // 解压到同名子文件夹 = 一话；失败明说整夹未完成，不缺话假成功
            let stem = (f.1 as NSString).deletingPathExtension
            let to = dest.appendingPathComponent(stem, isDirectory: true)
            try FileManager.default.createDirectory(at: to, withIntermediateDirectories: true)
            do {
                if ["rar", "cbr"].contains(local.pathExtension.lowercased()), !ReadZip.isZip(local) {
                    try MYZDrive.unrar(local, to: to) { _, _ in }
                } else {
                    try MYZDrive.unzip(local, to: to, imagesOnly: true) { _, _ in }
                }
            } catch {
                throw ImportError.failed("「\((f.1 as NSString).lastPathComponent)」解压失败（\(error.localizedDescription)），整夹导入未完成")
            }
            done940 += 1
            progress(done940, total940)
        }
    }
}

/// 下载进度（任务级 delegate）
private final class DownloadProgress: NSObject, URLSessionDownloadDelegate, @unchecked Sendable {
    let report: @Sendable (Double) -> Void
    init(_ report: @escaping @Sendable (Double) -> Void) { self.report = report }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didWriteData _: Int64,
                    totalBytesWritten written: Int64, totalBytesExpectedToWrite total: Int64) {
        if total > 0 { report(Double(written) / Double(total)) }
    }
    func urlSession(_ session: URLSession, downloadTask: URLSessionDownloadTask, didFinishDownloadingTo location: URL) {}
}

private final class MultiStatusParser: NSObject, XMLParserDelegate {
    struct Response { var href = ""; var isCollection = false; var length: Int64 = 0; var displayName: String? }
    var responses: [Response] = []
    private var current: Response?
    private var text = ""

    func parser(_ p: XMLParser, didStartElement name: String, namespaceURI: String?, qualifiedName: String?,
                attributes: [String: String] = [:]) {
        text = ""
        if name == "response" { current = Response() }
        if name == "collection" { current?.isCollection = true }
    }
    func parser(_ p: XMLParser, foundCharacters s: String) { text += s }
    func parser(_ p: XMLParser, didEndElement name: String, namespaceURI: String?, qualifiedName: String?) {
        let t = text.trimmingCharacters(in: .whitespacesAndNewlines)
        switch name {
        case "href": current?.href = t
        case "getcontentlength": current?.length = Int64(t) ?? 0
        case "displayname": current?.displayName = t
        case "response": if let c = current { responses.append(c) }; current = nil
        default: break
        }
    }
}

// MARK: - 服务器列表（我的 › WebDAV）

@MainActor @Observable
final class DAVServers {
    static let shared = DAVServers()
    /// 940 服务器表损坏提示（已备份/抢救结果；备份失败时暂停写，不清零覆盖）
    var corruptNotice940: String? = nil
    private var saveBlocked940 = false
    var list: [DAVServer] {
        didSet { persist940() }
    }
    private init() {
        guard let d = UserDefaults.standard.data(forKey: "davServers") else {
            if UserDefaults.standard.object(forKey: "davServers") != nil {
                saveBlocked940 = true
                corruptNotice940 = "WebDAV 服务器表读不出来，已暂停写入以免覆盖原件。"
            }
            list = []
            return
        }
        if let m = try? JSONDecoder().decode([DAVServer].self, from: d) { list = m; return }
        let dec = JSONDecoder()
        let arr = (try? JSONSerialization.jsonObject(with: d)) as? [Any] ?? []
        list = arr.compactMap { v in
            (try? JSONSerialization.data(withJSONObject: v)).flatMap { try? dec.decode(DAVServer.self, from: $0) }
        }
        do {
            let f = DateFormatter(); f.locale = Locale(identifier: "en_US_POSIX"); f.dateFormat = "yyyyMMdd-HHmmss"
            var dest = Store.root.appendingPathComponent("davServers.corrupt-\(f.string(from: Date()))")
            var n = 1
            while FileManager.default.fileExists(atPath: dest.path) {
                n += 1
                dest = Store.root.appendingPathComponent("davServers.corrupt-\(f.string(from: Date()))-\(n)")
            }
            try d.write(to: dest, options: .atomic)
            corruptNotice940 = "WebDAV 服务器表损坏，已备份原件（\(dest.lastPathComponent)），抢救回 \(list.count) 个。备份不会自动删除。"
        } catch {
            saveBlocked940 = true
            corruptNotice940 = "WebDAV 服务器表损坏且备份失败（\(error.localizedDescription)），已暂停写入以免覆盖原件，抢救回 \(list.count) 个。"
        }
    }
    private func persist940() {
        if saveBlocked940 {
            corruptNotice940 = "WebDAV 服务器改动暂未落盘：原表备份还没成功，已暂停写入以免覆盖原件。"
            return
        }
        do {
            UserDefaults.standard.set(try JSONEncoder().encode(list), forKey: "davServers")
        } catch {
            corruptNotice940 = "WebDAV 服务器保存失败（\(error.localizedDescription)），改动还没落盘。"
        }
    }
    func upsert(_ s: DAVServer, password: String) {
        MYZKeychain.save("dav-\(s.id.uuidString)", password)
        if let i = list.firstIndex(where: { $0.id == s.id }) { list[i] = s } else { list.append(s) }
    }
    func remove(_ s: DAVServer) {
        MYZKeychain.save("dav-\(s.id.uuidString)", "")
        list.removeAll { $0.id == s.id }
    }
}

struct WebDAVServersView: View {
    @State private var servers = DAVServers.shared
    @State private var editing: DAVServer?

    var body: some View {
        List {
            if let n = servers.corruptNotice940 {
                Label(n, systemImage: "exclamationmark.circle").font(Ink.caption).foregroundStyle(Ink.seal)
            }
            if servers.list.isEmpty {
                VStack(spacing: 10) {
                    Image(systemName: "externaldrive.connected.to.line.below").font(Ink.large).foregroundStyle(Ink.line)
                    Text("还没有服务器").foregroundStyle(Ink.ink)
                    Text("群晖、威联通、Nextcloud、坚果云、Alist 都可以").font(Ink.caption).foregroundStyle(Ink.muted)
                    Button("添加 WebDAV") { editing = DAVServer(name: "", url: "https://", user: "") }
                        .font(Ink.headline).foregroundStyle(.white)
                        .padding(.horizontal, 22).padding(.vertical, 10).background(Ink.seal, in: Capsule()).hit44(3)
                        .padding(.top, 6)
                }
                .frame(maxWidth: .infinity).padding(.vertical, 40)
                .listRowBackground(Color.clear)
            }
            ForEach(servers.list) { s in
                NavigationLink {
                    if let c = DAVClient(s) { DAVBrowserView(client: c, url: c.base, title: s.name) }
                    else { Text("服务器地址不对").foregroundStyle(Ink.muted) }
                } label: {
                    VStack(alignment: .leading, spacing: 3) {
                        Text(s.name.isEmpty ? s.url : s.name).foregroundStyle(Ink.ink)
                        Text(s.url).font(Ink.caption).foregroundStyle(Ink.muted).lineLimit(1)
                    }
                }
                .swipeActions {
                    Button("删除", role: .destructive) { servers.remove(s) }
                    Button("编辑") { editing = s }.tint(Ink.muted)
                }
            }
        }
        .scrollContentBackground(.hidden)
        .frame(maxWidth: Device.isPad ? 800 : .infinity)   // 978 WebDAV 封顶800居中，手机不变
        .frame(maxWidth: .infinity)
        .background { if Device.isPad { MangaPaperBackground() } else { Ink.paper.ignoresSafeArea() } }   // 978 iPad 换分镜纸；983 手机恢复原 Ink.paper 纯色
        .navigationTitle("WebDAV")
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            Button { editing = DAVServer(name: "", url: "https://", user: "") } label: { Image(systemName: "plus") }
                .accessibilityLabel("添加服务器")
        }
        .sheet(item: $editing) { DAVServerEditor(server: $0).sheetSize623(.large) }
    }
}

struct DAVServerEditor: View {
    @Environment(\.dismiss) private var dismiss
    @State var server: DAVServer
    @State private var password = ""
    @State private var testing = false
    @State private var result: String?

    var body: some View {
        NavigationStack {
            Form {
                Section {
                    TextField("名称（如 家里的 NAS）", text: $server.name).tint(.textSelection833)
                    TextField("地址 https://nas.local:5006/漫画", text: $server.url).tint(.textSelection833)
                        .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    TextField("用户名", text: $server.user).tint(.textSelection833).textInputAutocapitalization(.never).autocorrectionDisabled()
                    SecureField("密码", text: $password).tint(.textSelection833)
                } footer: { Text(DAVClient(server) == nil
                    ? "还差正确的服务器地址：要填主机名或 IP，如 https://nas.local:5006（只填 https:// 不能保存）。密码存在钥匙串里，坚果云要用「第三方应用密码」。"
                    : "密码存在钥匙串里。坚果云要用「第三方应用密码」。") }
                Section {
                    Button(testing ? "连接中…" : "测试连接") { Task { await test() } }.disabled(testing)
                    if let result { Text(result).font(Ink.body).foregroundStyle(result.hasPrefix("✓") ? Ink.ink : Ink.seal) }
                    // 933 保存灰着要写原因
                    if DAVClient(server) == nil {
                        Text("地址不对时不能保存：地址需以 http:// 或 https:// 开头").font(Ink.caption).foregroundStyle(Ink.seal)
                    }
                }
            }
            .scrollContentBackground(.hidden)
            .frame(maxWidth: Device.isPad ? 800 : .infinity)   // 978 编辑 Form 封顶800居中
            .frame(maxWidth: .infinity)
            .background { if Device.isPad { MangaPaperBackground() } else { Ink.paper.ignoresSafeArea() } }   // 983 同上，手机原样
            .navigationTitle(server.name.isEmpty ? "添加 WebDAV" : server.name)
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) {
                    Button("保存") { DAVServers.shared.upsert(server, password: password); dismiss() }
                        .disabled(DAVClient(server) == nil)
                }
            }
            .onAppear { password = MYZKeychain.read("dav-\(server.id.uuidString)") ?? "" }
        }
    }

    private func test() async {
        testing = true; defer { testing = false }
        // 940 测试连接不写钥匙串：取消编辑不改已存密码，只有「保存」才存
        guard let c = DAVClient(server, passwordOverride940: password) else { result = DAVError.badURL.localizedDescription; return }
        do { let n = try await c.list(c.base).count; result = "✓ 连接成功，根目录有 \(n) 项" }
        catch { result = error.localizedDescription }
    }
}

struct DAVBrowserView: View {
    @Environment(Library.self) private var library
    let client: DAVClient
    let url: URL
    let title: String
    @State private var items: [DAVItem] = []
    @State private var loading = true
    @State private var error: String?
    @State private var queued: Set<String> = []
    @State private var failed933: [String: String] = [:]   // 933 导入失败的行解锁可重试，并写明原因
    @State private var notice933: String? = nil

    var body: some View {
        List {
            if let error {
                VStack(alignment: .leading, spacing: 8) {
                    Label(error, systemImage: "exclamationmark.circle").foregroundStyle(Ink.seal)
                    Button("重新加载") { Task { await load() } }.font(Ink.headline).foregroundStyle(Ink.seal)
                }
            }
            if let notice933 {
                Label(notice933, systemImage: "info.circle").font(Ink.caption).foregroundStyle(Ink.muted)
            }
            ForEach(items) { item in
                if item.isDirectory {
                    NavigationLink {
                        DAVBrowserView(client: client, url: item.url, title: item.name)
                    } label: {
                        HStack {
                            row(item, icon: "folder.fill")
                            Spacer()
                            state933(item)
                        }
                    }
                    .swipeActions {
                        Button(failed933[item.id] == nil ? "整夹导入" : "重试整夹导入") { queue(item) }.tint(Ink.seal)
                    }
                } else if item.isBook {
                    Button { queue(item) } label: {
                        HStack {
                            row(item, icon: icon(for: item))
                            Spacer()
                            state933(item)
                            Image(systemName: queued.contains(item.id) ? "clock.circle.fill"
                                  : (failed933[item.id] == nil ? "arrow.down.circle" : "arrow.clockwise.circle.fill"))
                                .foregroundStyle(Ink.seal)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(queued.contains(item.id))
                    .accessibilityHint(queued.contains(item.id) ? "正在导入，完成后可再次导入"
                                       : (failed933[item.id] == nil ? "点按导入" : "上次导入失败，点按重试"))
                } else {
                    // 933 灰行写明为什么不能导
                    VStack(alignment: .leading, spacing: 2) {
                        row(item, icon: "doc")
                        Text("不支持导入（只导漫画压缩包 / EPUB / PDF）").font(Ink.caption).foregroundStyle(Ink.muted)
                    }
                    .opacity(0.55)
                }
            }
        }
        .overlay { if loading { ProgressView().tint(Ink.seal) } }
        .scrollContentBackground(.hidden)
        .frame(maxWidth: Device.isPad ? 800 : .infinity)   // 978 WebDAV 浏览封顶800居中，手机不变
        .frame(maxWidth: .infinity)
        .background { if Device.isPad { MangaPaperBackground() } else { Ink.paper.ignoresSafeArea() } }   // 978 iPad 换分镜纸；983 手机恢复原 Ink.paper 纯色
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if items.contains(where: { imageExtensions.contains($0.url.pathExtension.lowercased()) || $0.isDirectory }) {
                Button(queued.contains(url.absoluteString) ? "导入中…"
                       : (failed933[url.absoluteString] == nil ? "导入此文件夹" : "重试导入此文件夹")) {
                    queue(DAVItem(url: url, name: title, isDirectory: true, size: 0))
                }
                .disabled(queued.contains(url.absoluteString))
            }
        }
        .safeAreaInset(edge: .bottom) {
            if !library.jobs.isEmpty { ImportJobsCard().padding(.horizontal, 16).padding(.bottom, 8) }
        }
        .task { await load() }
        .refreshable { await load() }
    }

    private func load() async {
        loading = true; defer { loading = false }
        do { items = try await client.list(url); error = nil } catch { self.error = error.localizedDescription }
    }

    @ViewBuilder private func state933(_ item: DAVItem) -> some View {
        if queued.contains(item.id) {
            Text("导入中…").font(Ink.caption).foregroundStyle(Ink.muted)
        } else if let e = failed933[item.id] {
            Text("导入失败，点按重试：\(e)").font(Ink.caption).foregroundStyle(Ink.seal).lineLimit(2)
        }
    }

    private func queue(_ item: DAVItem) {
        guard !queued.contains(item.id) else { return }
        queued.insert(item.id)
        failed933[item.id] = nil
        notice933 = "已加入导入：\(item.name)"
        // 933 完成/失败/跳过都解锁这一行（原来 queued 永不清除，失败后整行永久禁用）
        let finish: @MainActor @Sendable (String?) -> Void = { err in
            queued.remove(item.id)
            if let err {
                failed933[item.id] = err
                notice933 = "导入未完成：\(item.name)（\(err)），点这一行可重试"
            } else {
                failed933[item.id] = nil
                notice933 = "导入成功：\(item.name)"
            }
        }
        if item.isDirectory { library.importRemoteFolder(item, client: client, onFinish933: finish) }
        else { library.importRemoteFile(item, client: client, onFinish933: finish) }
    }

    private func icon(for item: DAVItem) -> String {
        switch BookFormat.detect(item.url) {
        case .pdf: return "doc.richtext"
        case .epub: return "book.closed"
        case .images: return "photo"
        default: return "archivebox"
        }
    }

    private func row(_ item: DAVItem, icon: String) -> some View {
        HStack(spacing: 12) {
            Image(systemName: icon).foregroundStyle(item.isDirectory ? Ink.seal : Ink.muted).frame(width: 24)
            VStack(alignment: .leading, spacing: 2) {
                Text(item.name).foregroundStyle(Ink.ink).lineLimit(2)
                if !item.isDirectory { Text(item.size.fileSizeText).font(Ink.caption).foregroundStyle(Ink.muted) }
            }
        }
    }
}
