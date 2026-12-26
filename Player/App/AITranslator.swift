import SwiftUI

// MARK: - LLM providers for subtitle translation

enum AIProvider: String, CaseIterable, Identifiable, Codable {
    case deepseek, qwen, kimi, zhipu, doubao, siliconflow, hunyuan, openai, gemini, claude, grok, openrouter, custom
    var id: String { rawValue }

    var title: String {
        switch self {
        case .deepseek: return "DeepSeek"
        case .qwen: return "通义千问（阿里百炼）"
        case .kimi: return "Kimi（月之暗面）"
        case .zhipu: return "智谱 GLM"
        case .doubao: return "豆包（火山方舟）"
        case .siliconflow: return "硅基流动"
        case .hunyuan: return "腾讯混元"
        case .openai: return "OpenAI"
        case .gemini: return "Google Gemini"
        case .claude: return "Anthropic Claude"
        case .grok: return "xAI Grok"
        case .openrouter: return "OpenRouter"
        case .custom: return "自定义（OpenAI 兼容）"
        }
    }

    var defaultBase: String {
        switch self {
        case .deepseek: return "https://api.deepseek.com/v1"
        case .qwen: return "https://dashscope.aliyuncs.com/compatible-mode/v1"
        case .kimi: return "https://api.moonshot.cn/v1"
        case .zhipu: return "https://open.bigmodel.cn/api/paas/v4"
        case .doubao: return "https://ark.cn-beijing.volces.com/api/v3"
        case .siliconflow: return "https://api.siliconflow.cn/v1"
        case .hunyuan: return "https://api.hunyuan.cloud.tencent.com/v1"
        case .openai: return "https://api.openai.com/v1"
        case .gemini: return "https://generativelanguage.googleapis.com/v1beta/openai"
        case .claude: return "https://api.anthropic.com/v1"
        case .grok: return "https://api.x.ai/v1"
        case .openrouter: return "https://openrouter.ai/api/v1"
        case .custom: return "http://192.168.1.2:11434/v1"
        }
    }

    var defaultModel: String {
        switch self {
        case .deepseek: return "deepseek-chat"
        case .qwen: return "qwen-plus"
        case .kimi: return "moonshot-v1-32k"
        case .zhipu: return "glm-4-flash"
        case .doubao: return "doubao-1-5-pro-32k-250115"
        case .siliconflow: return "Qwen/Qwen2.5-7B-Instruct"
        case .hunyuan: return "hunyuan-turbos-latest"
        case .openai: return "gpt-4o-mini"
        case .gemini: return "gemini-2.5-flash"
        case .claude: return "claude-haiku-4-5"
        case .grok: return "grok-3-mini"
        case .openrouter: return "openai/gpt-4o-mini"
        case .custom: return "qwen2.5:7b"
        }
    }

    var keyHint: String {
        switch self {
        case .deepseek: return "platform.deepseek.com › API keys"
        case .qwen: return "bailian.console.aliyun.com › API-KEY"
        case .kimi: return "platform.moonshot.cn › API Key 管理"
        case .zhipu: return "open.bigmodel.cn › API Keys（glm-4-flash 免费）"
        case .doubao: return "console.volcengine.com/ark › API Key；模型填推理接入点 ID 或模型名"
        case .siliconflow: return "cloud.siliconflow.cn › API 密钥（Qwen2.5-7B 免费）"
        case .hunyuan: return "console.cloud.tencent.com/hunyuan › API KEY"
        case .openai: return "platform.openai.com › API keys"
        case .gemini: return "aistudio.google.com › Get API key"
        case .claude: return "console.anthropic.com › API Keys"
        case .grok: return "console.x.ai › API Keys"
        case .openrouter: return "openrouter.ai › Keys"
        case .custom: return "Ollama / LM Studio / One API 等，Key 可留空"
        }
    }
}

final class AITranslateConfig: ObservableObject {
    static let shared = AITranslateConfig()
    private let d = UserDefaults.standard

    @Published var provider: AIProvider { didSet { d.set(provider.rawValue, forKey: "aitr.provider"); reload() } }
    @Published var apiKey: String = "" { didSet { if !loading { Keychain.set(apiKey, for: "aitr.key.\(provider.rawValue)") } } }
    @Published var model: String = "" { didSet { if !loading { d.set(model, forKey: "aitr.model.\(provider.rawValue)") } } }
    @Published var baseURL: String = "" { didSet { if !loading { d.set(baseURL, forKey: "aitr.base.\(provider.rawValue)") } } }
    @Published var batchSize: Int { didSet { d.set(batchSize, forKey: "aitr.batch") } }
    @Published var concurrency: Int { didSet { d.set(concurrency, forKey: "aitr.conc") } }
    @Published var extraPrompt: String { didSet { d.set(extraPrompt, forKey: "aitr.prompt") } }
    private var loading = false

    private init() {
        provider = AIProvider(rawValue: d.string(forKey: "aitr.provider") ?? "") ?? .deepseek
        batchSize = d.object(forKey: "aitr.batch") as? Int ?? 40
        concurrency = d.object(forKey: "aitr.conc") as? Int ?? 3
        extraPrompt = d.string(forKey: "aitr.prompt") ?? ""
        reload()
    }

    private func reload() {
        loading = true
        apiKey = Keychain.get("aitr.key.\(provider.rawValue)") ?? ""
        model = d.string(forKey: "aitr.model.\(provider.rawValue)") ?? provider.defaultModel
        baseURL = d.string(forKey: "aitr.base.\(provider.rawValue)") ?? provider.defaultBase
        loading = false
    }

    var isReady: Bool { (!apiKey.isEmpty || provider == .custom) && !model.isEmpty && URL(string: baseURL) != nil }
}

/// Cumulative token usage per model on this device.
enum AIUsage {
    struct Row: Identifiable { var id: String { model }; let model: String; let input: Int; let output: Int; let calls: Int }
    private static let key = "aitr.usage"
    static func add(model: String, input: Int, output: Int) {
        DispatchQueue.main.async {
            var all = (UserDefaults.standard.dictionary(forKey: key) as? [String: [Int]]) ?? [:]
            var r = all[model] ?? [0, 0, 0]
            if r.count < 3 { r = [0, 0, 0] }
            r[0] += input; r[1] += output; r[2] += 1
            all[model] = r
            UserDefaults.standard.set(all, forKey: key)
        }
    }
    static var rows: [Row] {
        let all = (UserDefaults.standard.dictionary(forKey: key) as? [String: [Int]]) ?? [:]
        return all.compactMap { k, v in v.count >= 3 ? Row(model: k, input: v[0], output: v[1], calls: v[2]) : nil }
            .sorted { $0.input + $0.output > $1.input + $1.output }
    }
    static func reset() { UserDefaults.standard.removeObject(forKey: key) }
}

/// 888 一次翻译开工时定格的配置：中途在设置里换厂商/模型/Key 不串进正在跑的整份翻译，
/// 并发任务也不再边读边被 UI 改（原 chat 每批现读 shared）。
struct AISnapshot888 {
    let provider: AIProvider
    let apiKey: String
    let model: String
    let baseURL: String
    let extraPrompt: String
    var isReady: Bool { (!apiKey.isEmpty || provider == .custom) && !model.isEmpty && URL(string: baseURL) != nil }
}

extension AITranslateConfig {
    var snapshot888: AISnapshot888 {
        AISnapshot888(provider: provider, apiKey: apiKey, model: model, baseURL: baseURL, extraPrompt: extraPrompt)
    }
}

/// 888 翻译失败分类：决定重试/拆批/直接报错，不再一律拆到单句拿原文冒充
enum AITranslateFailure888: LocalizedError {
    case http(Int, String)
    case truncated(String)
    case malformed(String)
    var errorDescription: String? {
        switch self {
        case .http(let code, let msg): return msg.isEmpty ? "接口返回 \(code)" : msg
        case .truncated(let msg), .malformed(let msg): return msg
        }
    }
    /// 密钥/模型/地址类错误拆批重试也没用，直接报
    var isFatal888: Bool {
        if case .http(let code, _) = self { return code == 401 || code == 403 || code == 404 }
        return false
    }
    var isTransient888: Bool {
        if case .http(let code, _) = self { return code == 429 || code >= 500 }
        return false
    }
}

enum AITranslator {
    /// GET {base}/models (OpenAI-compatible; Claude uses x-api-key).
    static func listModels() async throws -> [String] {
        let cfg = AITranslateConfig.shared.snapshot888
        let base = cfg.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        guard let u = URL(string: base + "/models") else { throw AppError.message("接口地址无效") }
        var req = URLRequest(url: u); req.timeoutInterval = 20
        if cfg.provider == .claude {
            req.setValue(cfg.apiKey, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
        } else if !cfg.apiKey.isEmpty {
            req.setValue("Bearer \(cfg.apiKey)", forHTTPHeaderField: "Authorization")
        }
        let (data, resp) = try await URLSession.shared.data(for: req)
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        guard (200..<300).contains(code) else { throw AppError.message("获取模型失败（\(code)）") }
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        let arr = (obj?["data"] as? [[String: Any]]) ?? (obj?["models"] as? [[String: Any]]) ?? []
        let names = Array(Set(arr.compactMap { ($0["id"] as? String) ?? ($0["name"] as? String) })).sorted()
        guard !names.isEmpty else { throw AppError.message("接口没有返回模型列表（检查接口地址和 Key）") }
        return names
    }

    static func languageName(_ code: String) -> String {
        switch code {
        case "zh-Hans": return "简体中文"
        case "zh-Hant": return "繁體中文"
        case "en": return "English"
        case "ja": return "日本語"
        case "ko": return "한국어"
        default: return code
        }
    }

    /// One chat call.
    static func chat(system: String, user: String) async throws -> String {
        try await chatCore888(system: system, history: [("user", user)],
                              temperature: 0.2, maxTokens: 8000,
                              snap: AITranslateConfig.shared.snapshot888)
    }

    /// 851 AI 观影助手通用多轮 chat：与字幕翻译共用 AITranslateConfig
    /// （provider / baseURL / model / Keychain key），请求写法同 chat(system:user:)；
    /// history 为 (role, text)，role 只取 "user" / "assistant"。未配置直接抛错，不造假回复。
    static func chatAssistant851(system: String, history: [(String, String)]) async throws -> String {
        let snap = AITranslateConfig.shared.snapshot888
        guard snap.isReady else {
            throw AppError.message("还没有配置 AI 服务：请先到「设置 › AI 翻译」选择厂商并填写 API Key（自定义接口可留空），再回来提问。")
        }
        return try await chatCore888(system: system, history: history,
                                     temperature: 0.7, maxTokens: 2000, snap: snap)
    }

    /// 888 chat 核心（翻译/助手共用）：配置定格传入；空回复、被截断、HTTP 错误都明确抛错，
    /// 不再把空字符串当成功往下传（原 Claude 空 content 直接 return ""）。
    private static func chatCore888(system: String, history: [(String, String)],
                                    temperature: Double, maxTokens: Int,
                                    snap: AISnapshot888) async throws -> String {
        guard snap.isReady else {
            throw AppError.message("请先在「设置 › AI 翻译」里选择厂商并填写 API Key")
        }
        if Task.isCancelled { throw CancellationError() }
        let base = snap.baseURL.trimmingCharacters(in: .whitespacesAndNewlines).trimmingCharacters(in: CharacterSet(charactersIn: "/"))
        var req: URLRequest
        var body: [String: Any]
        if snap.provider == .claude {
            guard let u = URL(string: base + "/messages") else { throw AppError.message("接口地址无效") }
            req = URLRequest(url: u)
            req.setValue(snap.apiKey, forHTTPHeaderField: "x-api-key")
            req.setValue("2023-06-01", forHTTPHeaderField: "anthropic-version")
            body = ["model": snap.model, "max_tokens": maxTokens, "temperature": temperature, "system": system,
                    "messages": history.map { ["role": $0.0, "content": $0.1] }]
        } else {
            guard let u = URL(string: base + "/chat/completions") else { throw AppError.message("接口地址无效") }
            req = URLRequest(url: u)
            if !snap.apiKey.isEmpty { req.setValue("Bearer \(snap.apiKey)", forHTTPHeaderField: "Authorization") }
            if snap.provider == .openrouter { req.setValue("HarkPlayer", forHTTPHeaderField: "X-Title") }
            body = ["model": snap.model, "temperature": temperature, "stream": false,
                    "messages": [["role": "system", "content": system]] + history.map { ["role": $0.0, "content": $0.1] }]
        }
        req.httpMethod = "POST"
        req.timeoutInterval = 120
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try JSONSerialization.data(withJSONObject: body)
        let data: Data
        let resp: URLResponse
        do {
            (data, resp) = try await URLSession.shared.data(for: req)
        } catch let e as URLError where e.code == .cancelled {
            throw CancellationError()
        }
        if Task.isCancelled { throw CancellationError() }
        let code = (resp as? HTTPURLResponse)?.statusCode ?? 0
        let obj = (try? JSONSerialization.jsonObject(with: data)) as? [String: Any]
        guard (200..<300).contains(code) else {
            let msg = ((obj?["error"] as? [String: Any])?["message"] as? String) ?? (obj?["message"] as? String)
                ?? String(data: data.prefix(200), encoding: .utf8) ?? ""
            throw AITranslateFailure888.http(code, "\(snap.provider.title) 返回 \(code)：\(msg)")
        }
        if let u = obj?["usage"] as? [String: Any] {
            let inT = (u["prompt_tokens"] as? Int) ?? (u["input_tokens"] as? Int) ?? 0
            let outT = (u["completion_tokens"] as? Int) ?? (u["output_tokens"] as? Int) ?? 0
            AIUsage.add(model: snap.model, input: inT, output: outT)
        }
        // 输出被长度上限截断：译文必然缺句，明确报截断让上层拆批，不当完整结果
        let finish = ((obj?["choices"] as? [[String: Any]])?.first?["finish_reason"] as? String)
            ?? (obj?["stop_reason"] as? String)
        if finish == "length" || finish == "max_tokens" {
            throw AITranslateFailure888.truncated("\(snap.provider.title) 输出被截断（太长），需要拆小批次重试")
        }
        var text = ""
        if snap.provider == .claude {
            let parts = (obj?["content"] as? [[String: Any]]) ?? []
            text = parts.compactMap { $0["text"] as? String }.joined()
        } else {
            let msg = ((obj?["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])
            if let str = msg?["content"] as? String {
                text = str
            } else if let parts = msg?["content"] as? [[String: Any]] {
                text = parts.compactMap { $0["text"] as? String }.joined()
            }
        }
        guard !text.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty else {
            throw AITranslateFailure888.malformed("\(snap.provider.title) 没有返回内容")
        }
        return text
    }

    static func test() async -> String {
        do {
            let r = try await chat(system: "You are a translator.", user: "Translate to \(languageName(AppSettings.shared.translateTarget)): Hello, nice to meet you.")
            return "连接成功：" + r.trimmingCharacters(in: .whitespacesAndNewlines).prefix(60)
        } catch { return error.localizedDescription }
    }

    private static func systemPrompt(target: String, snap: AISnapshot888) -> String {
        var p = """
        You are a professional film and TV subtitle translator. Translate every subtitle line into \(languageName(target)).
        Rules: keep the meaning, tone and names natural for viewers; keep it concise like real subtitles; do not merge or split lines; \
        do not add notes. Input is a JSON array of strings. Output ONLY a JSON array of translated strings with exactly the same length and order.
        """
        let extra = snap.extraPrompt.trimmingCharacters(in: .whitespacesAndNewlines)
        if !extra.isEmpty { p += "\nExtra instructions from the viewer: " + extra }
        return p
    }

    /// 888 严格解析：只接受纯 JSON 字符串数组（可带代码围栏）。
    /// 原实现从第一个 [ 截到最后一个 ]，且把数字/null/对象用 "\(\$0)" 拼成译文，模型乱回也能蒙混过关。
    private static func parseArray888(_ s: String) -> [String]? {
        var t = s.trimmingCharacters(in: .whitespacesAndNewlines)
        if t.hasPrefix("```") {
            var lines = t.components(separatedBy: "\n")
            lines.removeFirst()
            if lines.last?.trimmingCharacters(in: .whitespaces).hasPrefix("```") == true { lines.removeLast() }
            t = lines.joined(separator: "\n").trimmingCharacters(in: .whitespacesAndNewlines)
        }
        guard t.hasPrefix("["), t.hasSuffix("]"),
              let d = t.data(using: .utf8),
              let arr = try? JSONSerialization.jsonObject(with: d) as? [Any] else { return nil }
        var out: [String] = []
        out.reserveCapacity(arr.count)
        for el in arr {
            guard let str = el as? String else { return nil }
            out.append(str)
        }
        return out
    }

    /// Translates a batch; if the model returns the wrong number of lines, splits and retries.
    /// 888 单句也失败就明确抛错，不再 return 原文冒充译文；密钥类错误不拆批空转；
    /// 整批原样返回原文（模型没翻译）判失败。
    static func translateBatch(_ lines: [String], target: String, context: String) async throws -> [String] {
        let snap = AITranslateConfig.shared.snapshot888
        guard snap.isReady else { throw AppError.message("请先在「设置 › AI 翻译」里选择厂商并填写 API Key") }
        return try await translateBatch888(lines, target: target, context: context, snap: snap, isTop888: true)
    }

    private static func translateBatch888(_ lines: [String], target: String, context: String,
                                          snap: AISnapshot888, isTop888: Bool) async throws -> [String] {
        if lines.isEmpty { return [] }
        if Task.isCancelled { throw CancellationError() }
        let input = String(data: try JSONSerialization.data(withJSONObject: lines), encoding: .utf8) ?? "[]"
        let user = (context.isEmpty ? "" : "Previous lines for context (do not translate): \(context)\n\n") + input
        var lastFailure: Error?
        for attempt in 0..<2 {
            if Task.isCancelled { throw CancellationError() }
            do {
                let out = try await chatCore888(system: systemPrompt(target: target, snap: snap),
                                                history: [("user", user)],
                                                temperature: 0.2, maxTokens: 8000, snap: snap)
                if let arr = parseArray888(out), arr.count == lines.count,
                   zip(arr, lines).allSatisfy({ !$0.0.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty
                       || $0.1.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty }) {
                    // 整批与原文逐句相同 = 模型没翻译（人名/数字单句相同不算，整批相同才判）
                    if isTop888, lines.count >= 3, arr == lines {
                        throw AITranslateFailure888.malformed("模型把原文原样返回了，没有翻译，未用原文冒充译文")
                    }
                    return arr
                }
                lastFailure = AITranslateFailure888.malformed("模型返回的句数/格式对不上（要 \(lines.count) 句）")
            } catch is CancellationError {
                throw CancellationError()
            } catch let e as AITranslateFailure888 {
                if e.isFatal888 { throw e }
                if case .malformed(let m) = e, m.contains("原样返回") { throw e }
                lastFailure = e
                // 限流/服务端错误：重试一次就报，不拆批加重限流
                if e.isTransient888, attempt == 1 { throw e }
                if e.isTransient888 { continue }
                break   // 截断/乱回：直接拆批，不原样重试
            } catch let e as URLError where e.code == .timedOut {
                lastFailure = e
                break   // 超时多半是批太大，拆小
            } catch {
                lastFailure = error
                if attempt == 1 { throw error }
            }
        }
        if lines.count <= 1 {
            throw lastFailure ?? AITranslateFailure888.malformed("模型没有按要求返回译文，未用原文冒充")
        }
        let mid = lines.count / 2
        let a = try await translateBatch888(Array(lines[..<mid]), target: target, context: context,
                                            snap: snap, isTop888: false)
        if Task.isCancelled { throw CancellationError() }
        let b = try await translateBatch888(Array(lines[mid...]), target: target,
                                            context: lines[..<mid].suffix(3).joined(separator: " / "),
                                            snap: snap, isTop888: false)
        return a + b
    }

    static func translateFile(_ url: URL, bilingual: Bool, progress: @escaping @MainActor (Int, Int) -> Void) async throws -> URL {
        let snap = AITranslateConfig.shared.snapshot888
        guard snap.isReady else { throw AppError.message("请先在「设置 › AI 翻译」里选择厂商并填写 API Key") }
        let data = try Data(contentsOf: url)
        guard let raw = SubtitleService.decode(data) else { throw AppError.message("无法读取字幕文件") }
        let cues = SubtitleTranslator.parse(raw, ext: url.pathExtension.lowercased())
        guard !cues.isEmpty else { throw AppError.message("字幕里没有可翻译的文本（图形字幕不支持翻译）") }
        let texts = cues.map { $0.text.replacingOccurrences(of: "\n", with: " ") }
        let cfg = AITranslateConfig.shared
        let size = max(5, min(cfg.batchSize, 200))
        let chunks = stride(from: 0, to: texts.count, by: size).map { $0..<min($0 + size, texts.count) }
        let target = AppSettings.shared.translateTarget
        var results = [Int: [String]]()
        var failures888: [(Range<Int>, String)] = []
        var done = 0
        let conc = max(1, min(cfg.concurrency, 8))
        await progress(0, chunks.count)
        let jobs: [(Int, [String], String, Range<Int>)] = chunks.enumerated().map { i, r in
            (i, Array(texts[r]), r.lowerBound > 0 ? texts[max(0, r.lowerBound - 3)..<r.lowerBound].joined(separator: " / ") : "", r)
        }
        try await withThrowingTaskGroup(of: (Int, [String]?, String?, Bool).self) { group in
            var next = 0
            while next < min(conc, jobs.count) {
                let j = jobs[next]; next += 1
                group.addTask {
                    do {
                        return (j.0, try await translateBatch888(j.1, target: target, context: j.2,
                                                                 snap: snap, isTop888: true), nil, false)
                    } catch is CancellationError {
                        return (j.0, nil, nil, true)
                    } catch {
                        return (j.0, nil, error.localizedDescription, false)
                    }
                }
            }
            while let (i, out, err, cancelled) = try await group.next() {
                if cancelled || Task.isCancelled {
                    group.cancelAll()
                    throw CancellationError()
                }
                if let out {
                    results[i] = out
                } else {
                    failures888.append((jobs[i].3, err ?? "翻译失败"))
                }
                done += 1
                await progress(done, chunks.count)
                // 888 有一段失败就不再开新段（省 token），在飞的跑完后整份判失败
                if failures888.isEmpty, next < jobs.count {
                    let j = jobs[next]; next += 1
                    group.addTask {
                        do {
                            return (j.0, try await translateBatch888(j.1, target: target, context: j.2,
                                                                     snap: snap, isTop888: true), nil, false)
                        } catch is CancellationError {
                            return (j.0, nil, nil, true)
                        } catch {
                            return (j.0, nil, error.localizedDescription, false)
                        }
                    }
                }
            }
        }
        if Task.isCancelled { throw CancellationError() }
        // 888 部分失败不报成功、不回存、不用原文补齐：明说失败段
        guard failures888.isEmpty else {
            let segs = failures888.prefix(3).map { "第 \($0.0.lowerBound + 1)–\($0.0.upperBound) 句" }.joined(separator: "、")
            let more = failures888.count > 3 ? "等 \(failures888.count) 段" : ""
            throw AppError.message("AI 翻译未完成：\(segs)\(more)失败（\(failures888[0].1)），其余未继续；未保存不完整译文，也没有用原文冒充")
        }
        guard results.count == chunks.count else {
            throw AppError.message("AI 翻译未完成（只完成 \(results.count)/\(chunks.count) 段），未保存不完整译文")
        }
        var out = ""
        for (ci, r) in chunks.enumerated() {
            guard let tr = results[ci], tr.count == r.count else {
                throw AppError.message("AI 翻译句数对不上（第 \(r.lowerBound + 1)–\(r.upperBound) 句），未保存不完整译文")
            }
            for (k, n) in r.enumerated() {
                let c = cues[n]
                out += "\(n + 1)\n\(c.start) --> \(c.end)\n\(tr[k])\n"
                if bilingual { out += texts[n] + "\n" }
                out += "\n"
            }
        }
        if Task.isCancelled { throw CancellationError() }
        let dir = FileManager.default.temporaryDirectory.appendingPathComponent("subs", isDirectory: true)
        try FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
        let dst = dir.appendingPathComponent("ai-\(UUID().uuidString.prefix(8)).srt")
        try out.data(using: .utf8)!.write(to: dst)
        return dst
    }
}

// MARK: - Settings UI

struct AITranslateSettings: View {
    var card694 = false   // 694 设置页卡片版；播放器面板仍用 Form Section 版
    @ObservedObject private var cfg = AITranslateConfig.shared
    @ObservedObject private var settings = AppSettings.shared
    @State private var testing = false
    @State private var testResult: String?
    @State private var models: [String] = []
    @State private var fetching = false
    @State private var modelNote: String?

    var body: some View {
        if card694 { cardBody694 } else { formBody694 }
    }

    private var formBody694: some View {
        Section {
            Picker("厂商", selection: $cfg.provider) {
                ForEach(AIProvider.allCases) { Text($0.title).tag($0) }
            }
            SecureField(cfg.provider == .custom ? "API Key（可留空）" : "API Key", text: $cfg.apiKey).tint(.textSelection833)
                .textInputAutocapitalization(.never).autocorrectionDisabled()
            HStack {
                Text("模型").foregroundStyle(.secondary)
                TextField(cfg.provider.defaultModel, text: $cfg.model).tint(.textSelection833)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().multilineTextAlignment(.trailing)
                LockedMenu {
                    if models.isEmpty { Text("点「获取模型列表」") }
                    ForEach(models, id: \.self) { m in Button(m) { cfg.model = m } }
                } label: { Image(systemName: "chevron.up.chevron.down") }.accessibilityLabel("选择模型").hit44(10)
            }
            Button {
                fetching = true; modelNote = nil
                Task {
                    do { models = try await AITranslator.listModels(); modelNote = "已获取 \(models.count) 个模型" }
                    catch { modelNote = error.localizedDescription }
                    fetching = false
                }
            } label: { HStack { Text("获取模型列表"); if fetching { Spacer(); ProgressView() } } }
            .disabled(fetching || URL(string: cfg.baseURL) == nil)
            if let n = modelNote { Text(n).font(.footnote).foregroundStyle(.secondary) }
            HStack {
                Text("接口地址").foregroundStyle(.secondary)
                TextField(cfg.provider.defaultBase, text: $cfg.baseURL).tint(.textSelection833)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                    .multilineTextAlignment(.trailing).font(.footnote)
            }
            Picker("翻译成", selection: $settings.translateTarget) {
                ForEach(AILanguages.targets, id: \.0) { Text($0.1).tag($0.0) }
            }
            Toggle("保留原文（双语）", isOn: $settings.bilingualSubs)
            Stepper("每次请求 \(cfg.batchSize) 句", value: $cfg.batchSize, in: 10...120, step: 10)
            Stepper("同时请求 \(cfg.concurrency) 个", value: $cfg.concurrency, in: 1...8)
            NavigationLink {
                AITranslateRules694()
            } label: {
                LabeledContent("自定义翻译规则", value: cfg.extraPrompt.isEmpty ? "默认" : "已设置")
            }
            Button {
                testing = true; testResult = nil
                Task { testResult = await AITranslator.test(); testing = false }
            } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("测试翻译服务")
                        Text("发送一句测试字幕，确认当前配置可以完成翻译。").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    if testing { ProgressView() } else { Image(systemName: "globe") }
                }
            }
            .disabled(testing || !cfg.isReady)
            if let r = testResult { Text(r).font(.footnote).foregroundStyle(r.hasPrefix("连接成功") ? .green : .orange) }
        } header: { Text("AI 翻译") } footer: {
            Text("用大模型翻译外挂字幕，比系统翻译更懂影视口语。Key 获取：\(cfg.provider.keyHint)。Key 只保存在本机钥匙串。")
        }
    }
}

// MARK: - 694 AI 翻译卡片版（设置页，背景随主页，真实厂商/Key/模型/规则/测试全保留）
extension AITranslateSettings {
    private var accent694: Color { Color(red: 0.30, green: 0.80, blue: 0.78) }
    private var chevron694: some View {
        Image(systemName: "chevron.right")
            .font(.system(size: 14, weight: .semibold))
            .foregroundStyle(.primary.opacity(0.35))
    }
    private var targetName694: String {
        AILanguages.targets.first { $0.0 == settings.translateTarget }?.1 ?? settings.translateTarget
    }

    @ViewBuilder var cardBody694: some View {
        SettingsSection(title: "AI 翻译",
                        footer: "用大模型翻译外挂字幕，比系统翻译更懂影视口语。Key 获取：\(cfg.provider.keyHint)。Key 只保存在本机钥匙串。",
                        dividerInset: 16) {
            PlainRow687(title: "厂商") {
                Menu {
                    ForEach(AIProvider.allCases) { v in Button(v.title) { cfg.provider = v } }
                } label: { MenuValue684(cfg.provider.title) }
            }
            KeyFieldRow692(title: "API Key",
                           placeholder: cfg.provider == .custom ? "API Key（可留空）" : "粘贴 Key",
                           text: $cfg.apiKey)
            PlainRow687(title: "模型") {
                HStack(spacing: 8) {
                    TextField(cfg.provider.defaultModel, text: $cfg.model).tint(.textSelection833)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                        .multilineTextAlignment(.trailing)
                        .font(.system(size: 15)).foregroundStyle(.primary.opacity(0.85))
                        .frame(minWidth: 120)
                    LockedMenu {
                        if models.isEmpty { Text("点「获取模型列表」") }
                        ForEach(models, id: \.self) { m in Button(m) { cfg.model = m } }
                    } label: {
                        Image(systemName: "chevron.up.chevron.down")
                            .font(.system(size: 12, weight: .semibold))
                            .foregroundStyle(.primary.opacity(0.6))
                    }.accessibilityLabel("选择模型").hit44(10)
                }
            }
            Button {
                fetching = true; modelNote = nil
                Task {
                    do { models = try await AITranslator.listModels(); modelNote = "已获取 \(models.count) 个模型" }
                    catch { modelNote = error.localizedDescription }
                    fetching = false
                }
            } label: {
                HStack(spacing: 8) {
                    Spacer()
                    if fetching { ProgressView().tint(accent694) }
                    else { Image(systemName: "arrow.triangle.2.circlepath") }
                    Text("获取模型列表")
                }
                .font(.system(size: 17, weight: .medium))
                .foregroundStyle(accent694)
                .padding(.horizontal, 16)
                .frame(minHeight: 52)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(fetching || URL(string: cfg.baseURL) == nil)
            .opacity(URL(string: cfg.baseURL) == nil ? 0.4 : 1)
            if let n = modelNote {
                Text(n).font(.system(size: 13)).foregroundStyle(.primary.opacity(0.55))
                    .frame(maxWidth: .infinity, alignment: .leading)
                    .padding(.horizontal, 16).padding(.vertical, 10)
            }
            PlainRow687(title: "接口地址") {
                TextField(cfg.provider.defaultBase, text: $cfg.baseURL).tint(.textSelection833)
                    .multilineTextAlignment(.trailing)
                    .font(.system(size: 15))
                    .foregroundStyle(.primary.opacity(0.6))
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                    .keyboardType(.URL)
                    .frame(minWidth: 170)
            }
            PlainRow687(title: "翻译成") {
                Menu {
                    ForEach(AILanguages.targets, id: \.0) { l in
                        Button(l.1) { settings.translateTarget = l.0 }
                    }
                } label: { MenuValue684(targetName694) }
            }
            PlainToggleRow687(title: "保留原文（双语）", isOn: $settings.bilingualSubs)
            StepperRow694(title: "每次请求", unit: "句", value: $cfg.batchSize, range: 10...120, step: 10)
            StepperRow694(title: "同时请求", unit: "个", value: $cfg.concurrency, range: 1...8, step: 1)
            NavigationLink { AITranslateRules694() } label: {
                PlainRow687(title: "自定义翻译规则") {
                    HStack(spacing: 6) {
                        Text(cfg.extraPrompt.isEmpty ? "默认" : "已设置").foregroundStyle(.primary.opacity(0.5))
                        chevron694
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            Button {
                testing = true; testResult = nil
                Task { testResult = await AITranslator.test(); testing = false }
            } label: {
                HStack(spacing: 12) {
                    VStack(alignment: .leading, spacing: 3) {
                        Text("测试翻译服务").font(.system(size: 17, weight: .medium)).foregroundStyle(accent694)
                        Text(testResult ?? (cfg.isReady ? "发送一句测试字幕，确认当前配置可以完成翻译" : "先填写 API Key"))
                            .font(.system(size: 13))
                            .foregroundStyle(testResult?.hasPrefix("连接成功") == true ? .green : .primary.opacity(0.45))
                    }
                    Spacer()
                    if testing { ProgressView().tint(accent694) }
                    else { Image(systemName: "globe").foregroundStyle(.primary.opacity(0.5)) }
                }
                .padding(.horizontal, 16)
                .padding(.vertical, 12)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .disabled(testing || !cfg.isReady)
            .opacity(cfg.isReady ? 1 : 0.5)
        }
    }
}

struct StepperRow694: View {
    let title: String
    let unit: String
    @Binding var value: Int
    let range: ClosedRange<Int>
    var step: Int = 1
    var body: some View {
        HStack(spacing: 12) {
            Text(title).font(.system(size: 17)).foregroundStyle(.primary)
            Spacer()
            Text("\(value) \(unit)")
                .font(.system(size: 17).monospacedDigit())
                .foregroundStyle(.primary.opacity(0.6))
            Stepper("", value: $value, in: range, step: step).labelsHidden()
        }
        .padding(.horizontal, 16)
        .frame(minHeight: 56)
    }
}

// MARK: - 694 自定义翻译规则子页（同设计，背景随主页）
struct AITranslateRules694: View {
    @ObservedObject private var cfg = AITranslateConfig.shared

    var body: some View {
        SettingsPage(title: "自定义翻译规则") {
            SettingsSection(title: "翻译规则",
                            footer: "会附加在 AI 翻译的提示词后面。留空用默认规则。",
                            dividerInset: 16) {
                TextField("", text: $cfg.extraPrompt,
                          prompt: Text("如：人名保留英文、口语化、粤语对白翻成普通话")
                              .foregroundStyle(.primary.opacity(0.3)),
                          axis: .vertical).tint(.textSelection833)
                    .lineLimit(4...12)
                    .font(.system(size: 16))
                    .foregroundStyle(.primary)
                    .padding(16)
            }
        }
        .scrollDismissesKeyboard(.interactively)
    }
}
