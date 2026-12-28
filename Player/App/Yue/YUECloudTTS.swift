import Foundation
import CryptoKit

// 听书引擎：系统 / Edge 神经语音 / Kokoro
enum YUETTSEngine: String, CaseIterable, Identifiable {
    case system = "系统", edge = "Edge", kokoro = "Kokoro"
    var id: String { rawValue }

    /// 每个云端引擎的 8 个中文音色（id, 显示名）
    var voices: [(id: String, name: String)] {
        switch self {
        case .system: return []
        case .edge: return [
            ("zh-CN-XiaoxiaoNeural", "晓晓 · 温暖女声"),
            ("zh-CN-XiaoyiNeural", "晓伊 · 活泼女声"),
            ("zh-CN-YunxiNeural", "云希 · 阳光男声"),
            ("zh-CN-YunjianNeural", "云健 · 磁性男声"),
            ("zh-CN-YunxiaNeural", "云夏 · 少年音"),
            ("zh-CN-YunyangNeural", "云扬 · 播音男声"),
            ("zh-CN-liaoning-XiaobeiNeural", "晓北 · 东北话"),
            ("zh-CN-shaanxi-XiaoniNeural", "晓妮 · 陕西话"),
        ]
        case .kokoro: return [
            ("zf_xiaobei", "小贝 · 女声"),
            ("zf_xiaoni", "小妮 · 女声"),
            ("zf_xiaoxiao", "小小 · 女声"),
            ("zf_xiaoyi", "小艺 · 女声"),
            ("zm_yunjian", "云健 · 男声"),
            ("zm_yunxi", "云希 · 男声"),
            ("zm_yunxia", "云夏 · 男声"),
            ("zm_yunyang", "云扬 · 男声"),
        ]
        }
    }
    var defaultVoice: String { voices.first?.id ?? "" }
}

/// 云端 TTS：把一句话合成为 MP3 数据
protocol YUECloudTTS {
    func synthesize(_ text: String, voice: String, rate: Float) async throws -> Data
}

enum YUETTSError: LocalizedError {
    case badResponse(String), noAudio, timeout937(String)
    var errorDescription: String? {
        switch self {
        case .badResponse(let s): return "语音服务出错：\(s)"
        case .noAudio: return "没有收到音频"
        case .timeout937(let s): return s   // 937 超时明说，不再无限等
        }
    }
}

/// 937 异步超时：超时抛 timeout937，原任务取消
func yueWithTimeout937<T: Sendable>(_ seconds: Double, _ what: String,
                                    _ work: @escaping @Sendable () async throws -> T) async throws -> T {
    try await withThrowingTaskGroup(of: T.self) { group in
        group.addTask { try await work() }
        group.addTask {
            try await Task.sleep(nanoseconds: UInt64(seconds * 1_000_000_000))
            throw YUETTSError.timeout937(what)
        }
        guard let first = try await group.next() else { throw YUETTSError.noAudio }
        group.cancelAll()
        return first
    }
}

// MARK: - Edge 神经语音（Edge 浏览器「大声朗读」同款接口，免费、无需 Key）

/// 非官方接口：微软可能调整校验，失效时更新 trustedToken / secVersion 即可
struct YUEEdgeTTS: YUECloudTTS {
    static let trustedToken = "6A5AA1D4EAFF4E9FB37E23D68491D6F4"
    static let secVersion = "2-143.0.3650.75"      // Hark 影音：v1 已失效，换成 App 里在用的 v2（同 ReadingListen.swift 的 EdgeTTS）

    /// Sec-MS-GEC：Windows 文件时间（取整到 5 分钟）+ Token 的 SHA256 大写十六进制
    static func secMSGEC() -> String {
        // Hark 影音：v2 的 Sec-MS-GEC（EdgeGEC，ReadingListen.swift）；下面是原 v1 算法，留着不用
        if secVersion.hasPrefix("2-") { return EdgeGEC.token(Date().timeIntervalSince1970, trustedToken) }
        var secs = Date().timeIntervalSince1970 + 11_644_473_600
        secs -= secs.truncatingRemainder(dividingBy: 300)
        let ticks = UInt64(secs) * 10_000_000
        let digest = SHA256.hash(data: Data("\(ticks)\(trustedToken)".utf8))
        return digest.map { String(format: "%02X", $0) }.joined()
    }

    func synthesize(_ text: String, voice: String, rate: Float) async throws -> Data {
        // 937 Edge 超时：20 秒没合成完就报错走系统语音兜底，不再无限转圈
        try await yueWithTimeout937(20, "Edge 人声连接超时（20 秒），已改用系统语音") {
            try await synthesizeInner937(text, voice: voice, rate: rate)
        }
    }

    private func synthesizeInner937(_ text: String, voice: String, rate: Float) async throws -> Data {
        let connID = UUID().uuidString.replacingOccurrences(of: "-", with: "")
        var comps = URLComponents(string: "wss://speech.platform.bing.com/consumer/speech/synthesize/readaloud/edge/v1")!
        comps.queryItems = [
            .init(name: "TrustedClientToken", value: Self.trustedToken),
            .init(name: "Sec-MS-GEC", value: Self.secMSGEC()),
            .init(name: "Sec-MS-GEC-Version", value: Self.secVersion),
            .init(name: "ConnectionId", value: connID),
        ]
        var req = URLRequest(url: comps.url!)
        req.setValue("chrome-extension://jdiccldimpdaibmpdkjnbmckianbfold", forHTTPHeaderField: "Origin")
        req.setValue("Mozilla/5.0 (Windows NT 10.0; Win64; x64) AppleWebKit/537.36 (KHTML, like Gecko) Chrome/143.0.0.0 Safari/537.36 Edg/143.0.0.0",
                     forHTTPHeaderField: "User-Agent")      // Hark 影音：和 Sec-MS-GEC-Version 2-143 对应
        req.setValue("no-cache", forHTTPHeaderField: "Pragma")
        req.setValue("no-cache", forHTTPHeaderField: "Cache-Control")
        req.setValue("muid=\((0..<16).map { _ in String(format: "%02X", UInt8.random(in: 0...255)) }.joined());", forHTTPHeaderField: "Cookie")

        let ws = URLSession.shared.webSocketTask(with: req)
        ws.resume()
        defer { ws.cancel(with: .normalClosure, reason: nil) }

        let ts = Self.timestamp()
        let config = """
        X-Timestamp:\(ts)\r\nContent-Type:application/json; charset=utf-8\r\nPath:speech.config\r\n\r\n\
        {"context":{"synthesis":{"audio":{"metadataoptions":{"sentenceBoundaryEnabled":"false","wordBoundaryEnabled":"false"},"outputFormat":"audio-24khz-48kbitrate-mono-mp3"}}}}
        """
        try await ws.send(.string(config))

        let pct = Int(((rate - 1) * 100).rounded())
        let ssml = """
        <speak version='1.0' xmlns='http://www.w3.org/2001/10/synthesis' xml:lang='zh-CN'>\
        <voice name='\(voice)'><prosody pitch='+0Hz' rate='\(pct >= 0 ? "+" : "")\(pct)%' volume='+0%'>\(Self.escape(text))</prosody></voice></speak>
        """
        let msg = "X-RequestId:\(connID)\r\nContent-Type:application/ssml+xml\r\nX-Timestamp:\(ts)Z\r\nPath:ssml\r\n\r\n\(ssml)"
        try await ws.send(.string(msg))

        var audio = Data()
        while true {
            try Task.checkCancellation()   // 937 超时/切句取消时退出
            switch try await ws.receive() {
            case .string(let s):
                if s.contains("Path:turn.end") {
                    if audio.isEmpty { throw YUETTSError.noAudio }
                    return audio
                }
            case .data(let d):
                // 前 2 字节（大端）是头部长度，头部含 Path:audio，后面是 MP3 片段
                guard d.count > 2 else { continue }
                let headLen = Int(d[d.startIndex]) << 8 | Int(d[d.startIndex + 1])
                let bodyStart = d.startIndex + 2 + headLen
                guard bodyStart <= d.endIndex else { continue }
                let head = String(decoding: d[(d.startIndex + 2)..<bodyStart], as: UTF8.self)
                if head.contains("Path:audio") { audio.append(d[bodyStart...]) }
            @unknown default: break
            }
        }
    }

    private static func timestamp() -> String {
        let f = DateFormatter()
        f.locale = Locale(identifier: "en_US_POSIX")
        f.timeZone = TimeZone(identifier: "GMT")
        f.dateFormat = "EEE MMM dd yyyy HH:mm:ss 'GMT+0000 (Coordinated Universal Time)'"
        return f.string(from: Date())
    }

    private static func escape(_ s: String) -> String {
        s.replacingOccurrences(of: "&", with: "&amp;").replacingOccurrences(of: "<", with: "&lt;")
         .replacingOccurrences(of: ">", with: "&gt;").replacingOccurrences(of: "'", with: "&apos;")
         .replacingOccurrences(of: "\"", with: "&quot;")
    }
}

// MARK: - Kokoro（自建服务，OpenAI 兼容接口，如 Kokoro-FastAPI）

/// 例：docker run -p 8880:8880 ghcr.io/remsky/kokoro-fastapi-cpu
/// 服务器地址填 http://电脑局域网IP:8880 ；http 地址需在 Info.plist 允许 NSAllowsLocalNetworking
struct YUEKokoroTTS: YUECloudTTS {
    var server: String

    func synthesize(_ text: String, voice: String, rate: Float) async throws -> Data {
        let base = server.trimmingCharacters(in: CharacterSet(charactersIn: "/ "))
        guard let url = URL(string: base + "/v1/audio/speech"), url.host != nil else {
            throw YUETTSError.badResponse("Kokoro 服务器地址无效（\(server)），请检查听书设置里的地址")
        }
        var req = URLRequest(url: url, timeoutInterval: 30)
        req.httpMethod = "POST"
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: [
            "model": "kokoro", "input": text, "voice": voice,
            "response_format": "mp3", "speed": rate, "lang_code": "z",
        ])
        let data: Data, resp: URLResponse
        do {
            (data, resp) = try await URLSession.shared.data(for: req)
        } catch let e as URLError {
            // 937 Kokoro 错误可见：连不上/超时分开明说，带地址方便排查
            switch e.code {
            case .timedOut: throw YUETTSError.timeout937("Kokoro 服务器响应超时（\(base)），已改用系统语音")
            case .cannotConnectToHost, .cannotFindHost, .notConnectedToInternet, .networkConnectionLost:
                throw YUETTSError.badResponse("连不上 Kokoro 服务器（\(base)）：请确认服务已启动、手机与电脑在同一 Wi-Fi")
            default: throw YUETTSError.badResponse("Kokoro 请求失败：\(e.localizedDescription)")
            }
        }
        guard let http = resp as? HTTPURLResponse, http.statusCode == 200 else {
            let code = (resp as? HTTPURLResponse)?.statusCode ?? -1
            let detail = String(data: data.prefix(200), encoding: .utf8) ?? ""
            throw YUETTSError.badResponse("Kokoro 服务器返回 HTTP \(code)" + (detail.isEmpty ? "" : "：\(detail)"))
        }
        guard !data.isEmpty else { throw YUETTSError.badResponse("Kokoro 服务器返回了空音频") }
        return data
    }
}
