// 来自「书斋」，合并进「阅」（2026-12-13）
import Foundation
import Network

/// 极简 HTTP/1.1 服务器（Network.framework）。每个连接处理一个请求后关闭。
/// 路由：GET / → 上传页；POST /upload → multipart 上传；GET /list → 已导入书名 JSON
final class YUEHTTPServer: @unchecked Sendable {
    static let maxBodySize = 1024 * 1024 * 1024  // 1 GB

    let port: UInt16
    /// 937 访问令牌：同 Wi-Fi 的人没有令牌不能上传/看书单（地址里 ?t= 带上）
    let token937: String
    /// 日志回调（在内部队列调用）
    var onLog: (@Sendable (String) -> Void)?
    /// 监听状态回调：true = 就绪，false = 停止/失败
    var onStateChange: (@Sendable (Bool, String?) -> Void)?

    private let queue = DispatchQueue(label: "com.yue.httpserver")
    private var listener: NWListener?
    private var connections: [ObjectIdentifier: YUEHTTPConnection] = [:]

    init(port: UInt16 = 8080, token937: String = "") { self.port = port; self.token937 = token937 }

    func start() throws {
        guard listener == nil, let nwPort = NWEndpoint.Port(rawValue: port) else { return }
        let params = NWParameters.tcp
        params.allowLocalEndpointReuse = true
        let l = try NWListener(using: params, on: nwPort)
        l.stateUpdateHandler = { [weak self] state in
            switch state {
            case .ready: self?.onStateChange?(true, nil)
            case .failed(let e):
                // 937 端口占用明说，不再笼统「监听失败」
                let msg: String
                if case .posix(let code) = e, code == .EADDRINUSE {
                    msg = "端口 \(self?.port ?? 8080) 被占用：可能传书服务已在运行，或别的 App 占着这个端口。关掉占用它的服务后重试。"
                } else if case .posix(let code) = e, code == .EACCES {
                    msg = "没有权限监听端口 \(self?.port ?? 8080)，请重启 App 后重试。"
                } else {
                    msg = "监听失败：\(e.localizedDescription)"
                }
                self?.onStateChange?(false, msg)
                self?.stop()
            case .cancelled: self?.onStateChange?(false, nil)
            default: break
            }
        }
        l.newConnectionHandler = { [weak self] conn in self?.accept(conn) }
        listener = l
        l.start(queue: queue)
    }

    func stop() {
        queue.async { [self] in
            listener?.cancel()
            listener = nil
            connections.values.forEach { $0.close() }
            connections.removeAll()
        }
    }

    private func accept(_ nw: NWConnection) {
        let conn = YUEHTTPConnection(connection: nw, server: self)
        let key = ObjectIdentifier(conn)
        connections[key] = conn
        conn.onClose = { [weak self] in self?.queue.async { self?.connections[key] = nil } }
        conn.start(queue: queue)
    }

    // MARK: - 路由

    fileprivate func handle(_ req: YUEHTTPRequest, respond: @escaping @Sendable (YUEHTTPResponse) -> Void) {
        let path = req.path.components(separatedBy: "?").first ?? req.path
        // 937 鉴权：所有路由都要带对令牌（?t= 或 X-YUE-Token 头），同 Wi-Fi 的陌生设备进不来
        let query937 = req.path.components(separatedBy: "?").dropFirst().joined(separator: "?")
        let given937 = query937.split(separator: "&").first { $0.hasPrefix("t=") }.map { String($0.dropFirst(2)) }
            ?? req.headers["x-yue-token"] ?? ""
        guard token937.isEmpty || given937 == token937 else {
            onLog?("已拒绝未带访问码的访问（\(req.method) \(path)）")
            if req.method == "GET" {
                respond(YUEHTTPResponse(status: 403, reason: "Forbidden", contentType: "text/html; charset=utf-8",
                    body: Data("<meta charset=utf-8><p style='font-family:sans-serif;padding:40px'>需要访问码：请用手机上「Wi-Fi 传书」页显示的完整地址打开（地址里带 ?t= 访问码）。</p>".utf8)))
            } else {
                respond(.json(["ok": false, "message": "访问码不对，请用手机上显示的完整地址"], status: 403))
            }
            return
        }
        switch (req.method, path) {
        case ("GET", "/"), ("GET", "/index.html"):
            respond(.html(YUEUploadPage.html(token937: token937)))
        case ("GET", "/list"):
            Task { @MainActor in
                let titles = YUELibrary.current?.books.map(\.title) ?? []
                respond(.json(["ok": true, "books": titles]))
            }
        case ("POST", "/upload"):
            respond(handleUpload(req))
        case ("GET", "/favicon.ico"):
            respond(YUEHTTPResponse(status: 204, reason: "No Content", contentType: "text/plain", body: Data()))
        default:
            respond(YUEHTTPResponse(status: 404, reason: "Not Found", contentType: "text/plain; charset=utf-8",
                                 body: Data("404 未找到".utf8)))
        }
    }

    private func handleUpload(_ req: YUEHTTPRequest) -> YUEHTTPResponse {
        let parts = YUEMultipartParser.parse(body: req.body, contentType: req.headers["content-type"] ?? "")
        guard !parts.isEmpty else {
            onLog?("上传失败：未找到文件")
            return .json(["ok": false, "message": "未找到文件"], status: 400)
        }
        var saved: [URL] = []
        var accepted: [String] = []
        var rejected: [String] = []
        for part in parts {
            let name = part.filename
            guard YUEBookFormat(fileExtension: (name as NSString).pathExtension) != nil else {
                rejected.append(name)
                onLog?("已拒绝 \(name)：仅支持 txt / epub / pdf")
                continue
            }
            let dir = YUEFileLocations.ensure(YUEFileLocations.temp.appendingPathComponent(UUID().uuidString, isDirectory: true))
            let url = dir.appendingPathComponent(name)
            do {
                try part.data.write(to: url, options: .atomic)
                saved.append(url)
                accepted.append(name)
                onLog?("已接收 \(name)（\(ByteCountFormatter.string(fromByteCount: Int64(part.data.count), countStyle: .file))）")
            } catch {
                rejected.append(name)
                onLog?("保存 \(name) 失败：\(error.localizedDescription)")
            }
        }
        if !saved.isEmpty {
            let files = saved
            Task { @MainActor in YUELibrary.current?.importBooks(files) }
        }
        let ok = !accepted.isEmpty
        return .json(["ok": ok, "accepted": accepted, "rejected": rejected,
                      "message": ok ? "已接收，正在导入" : "没有可导入的文件"], status: ok ? 200 : 415)
    }
}

// MARK: - 请求 / 响应

struct YUEHTTPRequest: Sendable {
    var method: String
    var path: String
    var headers: [String: String]   // key 小写
    var body: Data
}

struct YUEHTTPResponse: Sendable {
    var status: Int
    var reason: String
    var contentType: String
    var body: Data

    static func html(_ s: String) -> YUEHTTPResponse {
        YUEHTTPResponse(status: 200, reason: "OK", contentType: "text/html; charset=utf-8", body: Data(s.utf8))
    }

    static func json(_ obj: [String: Any], status: Int = 200) -> YUEHTTPResponse {
        let data = (try? JSONSerialization.data(withJSONObject: obj)) ?? Data("{}".utf8)
        return YUEHTTPResponse(status: status, reason: status == 200 ? "OK" : "Error",
                            contentType: "application/json; charset=utf-8", body: data)
    }

    func serialized() -> Data {
        var head = "HTTP/1.1 \(status) \(reason)\r\n"
        head += "Content-Type: \(contentType)\r\nContent-Length: \(body.count)\r\n"
        head += "Connection: close\r\nCache-Control: no-store\r\n\r\n"
        return Data(head.utf8) + body
    }
}

// MARK: - 连接

private final class YUEHTTPConnection: @unchecked Sendable {
    private let connection: NWConnection
    private weak var server: YUEHTTPServer?
    private var buffer = Data()
    private var head: YUEHTTPRequest?
    private var contentLength = 0
    private var finished = false
    var onClose: (() -> Void)?

    init(connection: NWConnection, server: YUEHTTPServer) {
        self.connection = connection
        self.server = server
    }

    func start(queue: DispatchQueue) {
        connection.stateUpdateHandler = { [weak self] state in
            switch state {
            case .failed, .cancelled: self?.onClose?()
            default: break
            }
        }
        connection.start(queue: queue)
        receive()
    }

    func close() { connection.cancel() }

    private func receive() {
        connection.receive(minimumIncompleteLength: 1, maximumLength: 256 * 1024) { [weak self] data, _, isComplete, error in
            guard let self else { return }
            if let data, !data.isEmpty { self.buffer.append(data) }
            self.process()
            if self.finished { return }
            if error != nil || isComplete { self.close(); return }
            self.receive()
        }
    }

    private func process() {
        if head == nil {
            guard let r = buffer.range(of: Data("\r\n\r\n".utf8)) else {
                if buffer.count > 64 * 1024 { fail(431, "Request Header Fields Too Large") }
                return
            }
            guard let req = parseHead(Data(buffer[buffer.startIndex..<r.lowerBound])) else {
                fail(400, "Bad Request"); return
            }
            buffer = Data(buffer[r.upperBound...])
            contentLength = Int(req.headers["content-length"] ?? "") ?? 0
            if contentLength > YUEHTTPServer.maxBodySize { fail(413, "Payload Too Large"); return }
            head = req
            if req.headers["expect"]?.lowercased() == "100-continue" {
                connection.send(content: Data("HTTP/1.1 100 Continue\r\n\r\n".utf8), completion: .idempotent)
            }
        }
        guard var req = head, buffer.count >= contentLength else { return }
        finished = true
        req.body = Data(buffer.prefix(contentLength))
        buffer = Data()
        guard let server else { close(); return }
        server.handle(req) { [weak self] response in self?.send(response) }
    }

    private func parseHead(_ data: Data) -> YUEHTTPRequest? {
        guard let text = String(data: data, encoding: .utf8) ?? String(data: data, encoding: .isoLatin1) else { return nil }
        let lines = text.components(separatedBy: "\r\n")
        let first = lines.first?.split(separator: " ") ?? []
        guard first.count >= 2 else { return nil }
        var headers: [String: String] = [:]
        for line in lines.dropFirst() {
            guard let colon = line.firstIndex(of: ":") else { continue }
            let key = line[..<colon].trimmingCharacters(in: .whitespaces).lowercased()
            headers[key] = line[line.index(after: colon)...].trimmingCharacters(in: .whitespaces)
        }
        return YUEHTTPRequest(method: String(first[0]).uppercased(), path: String(first[1]), headers: headers, body: Data())
    }

    private func fail(_ status: Int, _ reason: String) {
        finished = true
        send(YUEHTTPResponse(status: status, reason: reason, contentType: "text/plain", body: Data(reason.utf8)))
    }

    private func send(_ response: YUEHTTPResponse) {
        connection.send(content: response.serialized(), completion: .contentProcessed { [weak self] _ in
            self?.close()
        })
    }
}
