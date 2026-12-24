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

    init?(_ server: DAVServer) {
        var s = server.url.trimmingCharacters(in: .whitespaces)
        if !s.hasSuffix("/") { s += "/" }
        guard let u = URL(string: s), u.scheme?.hasPrefix("http") == true else { return nil }
        base = u; user = server.user; password = MYZKeychain.read("dav-\(server.id.uuidString)") ?? ""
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
        progress(1)
        return to
    }

    /// 递归下载文件夹里的图片，保留子文件夹结构
    func downloadImages(in folder: URL, to dest: URL, progress: @escaping @Sendable (Int, Int) -> Void) async throws {
        var files: [(URL, String)] = []
        func walk(_ u: URL, _ rel: String, depth: Int) async throws {
            for item in try await list(u) {
                if item.isDirectory, depth < 4 { try await walk(item.url, rel + item.name + "/", depth: depth + 1) }
                else if imageExtensions.contains(item.url.pathExtension.lowercased()) { files.append((item.url, rel + item.name)) }
            }
        }
        try await walk(folder, "", depth: 0)
        guard !files.isEmpty else { throw ImportError.noImages }
        for (i, f) in files.enumerated() {
            let (data, resp) = try await URLSession.shared.data(for: request(f.0))
            try check(resp)
            let to = dest.appendingPathComponent(f.1)
            try FileManager.default.createDirectory(at: to.deletingLastPathComponent(), withIntermediateDirectories: true)
            try data.write(to: to)
            progress(i + 1, files.count)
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
    var list: [DAVServer] {
        didSet { if let d = try? JSONEncoder().encode(list) { UserDefaults.standard.set(d, forKey: "davServers") } }
    }
    private init() {
        list = (UserDefaults.standard.data(forKey: "davServers")).flatMap { try? JSONDecoder().decode([DAVServer].self, from: $0) } ?? []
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
        .background(Ink.paper)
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
                } footer: { Text("密码存在钥匙串里。坚果云要用「第三方应用密码」。") }
                Section {
                    Button(testing ? "连接中…" : "测试连接") { Task { await test() } }.disabled(testing)
                    if let result { Text(result).font(Ink.body).foregroundStyle(result.hasPrefix("✓") ? Ink.ink : Ink.seal) }
                }
            }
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
        MYZKeychain.save("dav-\(server.id.uuidString)", password)
        guard let c = DAVClient(server) else { result = DAVError.badURL.localizedDescription; return }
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

    var body: some View {
        List {
            if let error {
                Label(error, systemImage: "exclamationmark.circle").foregroundStyle(Ink.seal)
            }
            ForEach(items) { item in
                if item.isDirectory {
                    NavigationLink {
                        DAVBrowserView(client: client, url: item.url, title: item.name)
                    } label: { row(item, icon: "folder.fill") }
                    .swipeActions {
                        Button("整夹导入") { queue(item) }.tint(Ink.seal)
                    }
                } else if item.isBook {
                    Button { queue(item) } label: {
                        HStack {
                            row(item, icon: icon(for: item))
                            Spacer()
                            Image(systemName: queued.contains(item.id) ? "checkmark.circle.fill" : "arrow.down.circle")
                                .foregroundStyle(Ink.seal)
                        }
                    }
                    .buttonStyle(.plain)
                    .disabled(queued.contains(item.id))
                } else {
                    row(item, icon: "doc").opacity(0.4)
                }
            }
        }
        .overlay { if loading { ProgressView().tint(Ink.seal) } }
        .scrollContentBackground(.hidden)
        .background(Ink.paper)
        .navigationTitle(title)
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if items.contains(where: { imageExtensions.contains($0.url.pathExtension.lowercased()) || $0.isDirectory }) {
                Button("导入此文件夹") {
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

    private func queue(_ item: DAVItem) {
        queued.insert(item.id)
        if item.isDirectory { library.importRemoteFolder(item, client: client) }
        else { library.importRemoteFile(item, client: client) }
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
