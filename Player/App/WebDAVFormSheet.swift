import SwiftUI

// 832 WebDAV 表单按用户 WebDAVFormSheet 代码落地，桥接现有源存储不建第二份：
// 用户代码的 WebDAVConfig/WebDAVStore/Keychain 不引入——现有 MediaSource 即模型、
// SourceStore 即列表，全部来源（含密码）已整体存钥匙串（Store.save → Keychain.setData "sources"），
// 保存走 SourceEditor.save()（判重/真连验证/自动扫描/选目录/toast 全保留）。
// 超时/信任自签存 source.extra，WebDAVProvider 真读（list/delete/put）。
// SheetDivider 与 787 音乐弹窗同名，用 831 改名 SourceSheetDivider831。

struct WebDAVFormSheet<Extra: View>: View {
    @Binding var source: MediaSource
    var busy = false
    var onCancel: () -> Void
    var onSave: () -> Void
    @ViewBuilder var extra: () -> Extra

    @State private var name: String
    @State private var address: String
    @State private var path: String
    @State private var user: String
    @State private var password: String
    @State private var timeout: Double
    @State private var allowInsecureTLS: Bool
    @State private var showAdvanced = false
    @State private var testState: TestState = .idle

    enum TestState: Equatable { case idle, testing, ok, failed(String) }

    init(source: Binding<MediaSource>, busy: Bool = false,
         onCancel: @escaping () -> Void, onSave: @escaping () -> Void,
         @ViewBuilder extra: @escaping () -> Extra) {
        _source = source
        self.busy = busy
        self.onCancel = onCancel
        self.onSave = onSave
        self.extra = extra
        let s = source.wrappedValue
        // 新建默认名 "WebDAV" 视为空，保存时按用户代码回填主机名
        _name = State(initialValue: s.host.trimmed.isEmpty && s.name == SourceKind.webdav.title ? "" : s.name)
        _user = State(initialValue: s.username)
        _password = State(initialValue: s.password)
        _timeout = State(initialValue: Double(s.extra["davTimeout832"] ?? "") ?? 15)
        _allowInsecureTLS = State(initialValue: s.extra["davInsecure832"] == "1")
        if let u = URL(string: s.host), let host = u.host {
            let port = u.port.map { ":\($0)" } ?? ""
            _address = State(initialValue: "\(u.scheme ?? "https")://\(host)\(port)")
            // C路832 回填不丢 query/fragment（带 token 的 DAV 地址原样保留在路径栏）
            var p832 = u.path == "/" ? "" : u.path
            if let q = u.query, !q.isEmpty { p832 += "?\(q)" }
            if let f = u.fragment, !f.isEmpty { p832 += "#\(f)" }
            _path = State(initialValue: p832)
        } else {
            _address = State(initialValue: s.host)
            _path = State(initialValue: "")
        }
    }

    private var fullURL: String {
        var a = address.trimmingCharacters(in: .whitespacesAndNewlines)
        if !a.isEmpty, !a.contains("://") { a = "https://" + a }
        while a.hasSuffix("/") { a.removeLast() }
        // 地址栏里直接带中文/空格路径同样编码，免保存钮静默禁用
        if a.contains(where: { !$0.isASCII || $0 == " " }) {
            let allowed832 = CharacterSet(charactersIn: "ABCDEFGHIJKLMNOPQRSTUVWXYZabcdefghijklmnopqrstuvwxyz0123456789-._~:/?#[]@!$&'()*+,;=%")
            a = a.addingPercentEncoding(withAllowedCharacters: allowed832) ?? a
        }
        let p = path.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        // C路832 路径编码：中文/空格路径原样拼 URL(string:) 为 nil，保存钮静默禁用无提示；
        // 按段 percent-encode（已编码的 %XX 不重复编码），query/fragment 部分原样保留。
        let split832 = p.split(separator: "?", maxSplits: 1, omittingEmptySubsequences: false)
        let pathPart832 = String(split832.first ?? "")
        let encoded832 = pathPart832.split(separator: "/", omittingEmptySubsequences: false)
            .map { seg -> String in
                let str = String(seg)
                return str.removingPercentEncoding == nil || str.contains("%")
                    ? str : (str.addingPercentEncoding(withAllowedCharacters: .urlPathAllowed) ?? str)
            }
            .joined(separator: "/")
        let tail832 = split832.count > 1 ? "?" + String(split832[1]) : ""
        let joined832 = encoded832 + tail832
        return joined832.isEmpty ? a : a + "/" + joined832
    }

    private var canSave: Bool {
        // 933 只填「https」会被拼成 https://https 以前能保存；主机名不能是协议词本身
        guard let host = URL(string: fullURL)?.host?.lowercased(), !host.isEmpty else { return false }
        return !["https", "http", "ftp", "webdav", "dav"].contains(host)
    }
    /// 933 保存灰时写明缺什么
    private var missingNote933: String? {
        if busy { return "正在保存验证，稍等一下" }
        if address.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty { return "还差服务器地址，填好才能保存" }
        if !canSave { return "地址不对：要填主机名或 IP，如 https://nas.local:5006（只填 https 不行）" }
        return nil
    }

    var body: some View {
        SourceSheet(title: "WebDAV",
                    cancelEnabled: !busy,
                    saveTitle: busy ? "保存中…" : "保存",
                    saveEnabled: canSave && !busy,
                    onCancel: onCancel,
                    onSave: save) {
            SheetSection(title: "名称") {
                SheetGroup {
                    SheetField(placeholder: "我的 NAS", text: $name)
                }
            }

            SheetSection(title: "服务器",
                         note: missingNote933 ?? "群晖、威联通、Nextcloud、坚果云、Alist 都可以，Alist 地址末尾加 /dav。") {
                SheetGroup {
                    SheetField(placeholder: "地址，如 https://nas.local:5006", text: $address, keyboard: .URL)
                    SourceSheetDivider831()
                    SheetField(placeholder: "路径（可选），如 /dav", text: $path, keyboard: .URL)
                }
            }

            SheetSection(title: "账号",
                         note: "坚果云请用「第三方应用密码」，不是登录密码。") {
                SheetGroup {
                    SheetField(placeholder: "用户名", text: $user)
                    SourceSheetDivider831()
                    SheetField(placeholder: "密码", text: $password, secure: true)
                }
            }

            SheetSection {
                SheetGroup {
                    SheetActionRow(title: "高级") { showAdvanced = true }
                }
            }

            SheetSection {
                SheetGroup {
                    SheetActionRow(title: testTitle,
                                   systemImage: testIcon,
                                   chevron: false,
                                   tint: testTint) {
                        Task { await test() }
                    }
                    .disabled(!canSave || testState == .testing)
                    .opacity(!canSave || testState == .testing ? 0.4 : 1)
                }
            }

            extra()
        }
        .sheet(isPresented: $showAdvanced) {
            WebDAVAdvancedSheet(timeout: $timeout, allowInsecureTLS: $allowInsecureTLS)
                .presentationDetents([.medium])
                .environment(\.colorScheme, .light)
        }
        .onChange(of: fullURL) { testState = .idle }
        .onChange(of: user) { testState = .idle }
        .onChange(of: password) { testState = .idle }
    }

    // MARK: 测试状态

    private var testTitle: String {
        switch testState {
        case .idle: "测试连接"
        case .testing: "连接中…"
        case .ok: "连接成功"
        case .failed(let m): "失败：\(m)"
        }
    }
    private var testIcon: String {
        switch testState {
        case .ok: "checkmark.circle"
        case .failed: "exclamationmark.triangle"
        default: "arrow.triangle.2.circlepath"
        }
    }
    private var testTint: Color {
        switch testState {
        case .ok: .green
        case .failed: .red
        default: .primary
        }
    }

    // MARK: 动作

    private func test() async {
        guard let url = URL(string: fullURL) else { return }
        testState = .testing

        var req = URLRequest(url: url, timeoutInterval: timeout)
        req.httpMethod = "PROPFIND"
        req.setValue("0", forHTTPHeaderField: "Depth")
        if !user.isEmpty {
            let token = Data("\(user):\(password)".utf8).base64EncodedString()
            req.setValue("Basic \(token)", forHTTPHeaderField: "Authorization")
        }

        let session = URLSession(configuration: .ephemeral,
                                 delegate: allowInsecureTLS ? InsecureTLSDelegate832() : nil,
                                 delegateQueue: nil)
        defer { session.finishTasksAndInvalidate() }

        do {
            let (data832, resp) = try await session.data(for: req)
            let http832 = resp as? HTTPURLResponse
            let code = http832?.statusCode ?? 0
            // C路832 真 PROPFIND 才报成功：普通网页/登录页重定向后 200 不是 WebDAV；
            // 认 207 Multi-Status、DAV 响应头或 multistatus 响应体。
            let isDAV832 = code == 207
                || http832?.value(forHTTPHeaderField: "DAV") != nil
                || String(decoding: data832.prefix(4096), as: UTF8.self).contains("multistatus")
            switch code {
            case 200..<300: testState = isDAV832 ? .ok : .failed("不是 WebDAV 地址")
            case 401, 403: testState = .failed("账号或密码错误")
            case 404: testState = .failed("路径不存在")
            case 405: testState = .failed("不是 WebDAV 地址")
            default: testState = .failed("HTTP \(code)")
            }
        } catch let e as URLError {
            switch e.code {
            case .timedOut: testState = .failed("超时")
            case .serverCertificateUntrusted, .serverCertificateHasBadDate,
                 .serverCertificateNotYetValid, .serverCertificateHasUnknownRoot:
                testState = .failed("证书不受信任，可在高级里放宽")
            case .cannotFindHost, .cannotConnectToHost: testState = .failed("找不到服务器")
            default: testState = .failed("无法连接")
            }
        } catch {
            testState = .failed("无法连接")
        }
    }

    /// 写回现有 MediaSource 后交 SourceEditor.save() 落盘（密码随 sources 整体进钥匙串）
    private func save() {
        let host = URL(string: fullURL)?.host ?? "WebDAV"
        source.name = name.trimmingCharacters(in: .whitespaces).isEmpty ? host : name
        source.host = fullURL
        source.username = user
        source.password = password
        source.extra["davTimeout832"] = String(Int(timeout))
        source.extra["davInsecure832"] = allowInsecureTLS ? "1" : "0"
        onSave()
    }
}

// MARK: - 高级

struct WebDAVAdvancedSheet: View {
    @Binding var timeout: Double
    @Binding var allowInsecureTLS: Bool
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        SourceSheet(title: "高级", cancelTitle: "完成", onCancel: { dismiss() }) {
            SheetSection(title: "连接") {
                SheetGroup {
                    HStack {
                        Text("超时").font(.system(size: 17))
                        Spacer()
                        Stepper("\(Int(timeout)) 秒", value: $timeout, in: 5...60, step: 5)
                            .fixedSize()
                            .font(.system(size: 15))
                            .foregroundStyle(.secondary)
                    }
                    .padding(.horizontal, SourceSheetMetrics.side)
                    .frame(height: SourceSheetMetrics.fieldH)
                }
            }
            SheetSection(title: "安全",
                         note: "只在局域网自签证书的 NAS 上打开。") {
                SheetGroup {
                    SheetToggleRow(title: "信任自签名证书", isOn: $allowInsecureTLS)
                }
            }
        }
    }
}

// MARK: - 自签证书（832 WebDAVProvider 共用）

final class InsecureTLSDelegate832: NSObject, URLSessionDelegate {
    func urlSession(_ session: URLSession,
                    didReceive challenge: URLAuthenticationChallenge) async
        -> (URLSession.AuthChallengeDisposition, URLCredential?) {
        if challenge.protectionSpace.authenticationMethod == NSURLAuthenticationMethodServerTrust,
           let trust = challenge.protectionSpace.serverTrust {
            return (.useCredential, URLCredential(trust: trust))
        }
        return (.performDefaultHandling, nil)
    }
}
