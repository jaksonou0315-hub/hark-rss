import SwiftUI
import Vision
import CoreImage
import CoreImage.CIFilterBuiltins
import Translation
import Security
import CryptoKit

// 墨与纸 · 阅读器增强（与 ComicApp.swift / Importer.swift / WebDAV.swift 放在同一个 target，iOS 18+）
// 画质增强 · 智能裁边 · AI 上色（云端：你的 Worker → 百炼 qwen-image；赛璐璐/水彩/厚涂/复古印刷）· 翻译（AI 翻译 / 本地翻译）

// MARK: - 选项

enum TranslateMode: String, CaseIterable, Identifiable {
    case off = "关闭", ai = "AI 翻译", local = "本地翻译"
    var id: String { rawValue }
    var footer: String {
        switch self {
        case .off:   return "识别画面里的文字并把译文贴回气泡。"
        case .ai:    return "调用你配置的大模型接口，口吻更自然，需要联网。"
        case .local: return "用 Apple 系统翻译，完全在本机离线完成，首次使用需下载语言包。"
        }
    }
}

struct PageOptions: Hashable {
    var enhance = false
    var autoCrop = true
    var colorStyle: ColorStyle = .none
    var translate: TranslateMode = .off
    var targetLang = "zh-Hans"
    var sourceLang = "auto"          // auto / ja / ko / en
    var processKey: String { "\(enhance)-\(autoCrop)" }
}

let targetLanguages: [(String, String)] = [
    ("zh-Hans", "简体中文"), ("zh-Hant", "繁體中文"), ("en", "English"), ("ja", "日本語"), ("ko", "한국어")
]

// MARK: - 单页视图：处理 + 翻译叠加

struct PageView: View {
    let page: PageItem
    let options: PageOptions
    @State private var image: UIImage?
    @State private var blocks: [TextBlock] = []
    @State private var translationConfig: TranslationSession.Configuration?
    @State private var scale: CGFloat = 1
    @State private var coloring = false
    @State private var colorError: String?

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .overlay { TranslationOverlay(blocks: blocks) }
                    .overlay(alignment: .bottom) { colorBadge }
            } else {
                ProgressView().tint(.white).frame(maxWidth: .infinity, minHeight: 420)
            }
        }
        .scaleEffect(scale)
        .gesture(MagnifyGesture().onChanged { scale = max(1, min($0.magnification, 3)) }
                    .onEnded { _ in withAnimation(.bouncy) { scale = 1 } })
        .task(id: options) { await load() }
        // 本地翻译：系统 Translation 框架，离线
        .translationTask(translationConfig) { session in
            let reqs = blocks.map { TranslationSession.Request(sourceText: $0.source, clientIdentifier: $0.id.uuidString) }
            guard !reqs.isEmpty, let res = try? await session.translations(from: reqs) else { return }
            let map = Dictionary(res.compactMap { r in r.clientIdentifier.map { ($0, r.targetText) } }, uniquingKeysWith: { a, _ in a })
            blocks = blocks.map { var b = $0; b.translated = map[b.id.uuidString]; return b }
        }
    }

    // 「赛璐璐上色中…」状态角标：墨色胶囊，出错时朱红图标
    @ViewBuilder private var colorBadge: some View {
        if options.colorStyle != .none, coloring || colorError != nil {
            HStack(spacing: 6) {
                if let colorError {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(Ink.seal)
                    Text(colorError).lineLimit(2)
                } else {
                    ProgressView().controlSize(.mini).tint(.white)
                    Text("\(options.colorStyle.rawValue)上色中…")
                }
            }
            .font(Ink.caption).foregroundStyle(.white)
            .padding(.horizontal, 12).padding(.vertical, 7)
            .background(Ink.ink.opacity(0.85), in: Capsule())
            .overlay(Capsule().stroke(.white.opacity(0.15)))
            .padding(14)
            .transition(.opacity)
        }
    }

    private func load() async {
        let item = page
        guard let src = await MYZDrive.load(item) else { return }   // 1.23.250 网盘页等下载（本机书照旧 item.load()）
        let base = await PageProcessor.shared.process(src, key: page.key, options: options)
        image = base
        blocks = []
        translationConfig = nil
        colorError = nil

        // 上色和翻译同时进行；文字在黑白原稿上识别更准，坐标是归一化的，套到上色图上一样对得上
        let style = options.colorStyle
        coloring = style != .none
        async let colored = colorize(base, style: style)

        if options.translate != .off, let cg = base.cgImage {
            let found = await TextRecognizer.recognize(cg)
            switch options.translate {
            case .ai:
                blocks = await MYZAITranslator.translate(found, to: options.targetLang)
            case .local:
                blocks = found
                translationConfig = .init(source: options.sourceLang == "auto" ? nil : Locale.Language(identifier: options.sourceLang),
                                         target: Locale.Language(identifier: options.targetLang))
            case .off: break
            }
        }

        if let c = await colored, !Task.isCancelled {
            withAnimation(.easeInOut(duration: 0.35)) { image = c }
        }
        withAnimation { coloring = false }
    }

    private func colorize(_ page: UIImage, style: ColorStyle) async -> UIImage? {
        guard style != .none else { return nil }
        do {
            return try await Colorizer.shared.colorize(page, key: self.page.key + "|" + options.processKey, style: style)   // 1.23.250 编译修正：参数 page 遮住了 self.page
        } catch {
            if !Task.isCancelled { colorError = error.localizedDescription }
            return nil
        }
    }
}

struct TranslationOverlay: View {
    let blocks: [TextBlock]
    var body: some View {
        GeometryReader { geo in
            ForEach(blocks.filter { $0.translated != nil }) { b in
                // Vision 坐标原点在左下，转成 SwiftUI 左上
                let r = CGRect(x: b.box.minX * geo.size.width,
                               y: (1 - b.box.maxY) * geo.size.height,
                               width: b.box.width * geo.size.width,
                               height: b.box.height * geo.size.height).insetBy(dx: -4, dy: -4)
                Text(b.translated ?? "")
                    .font(.system(size: max(10, min(r.height / 2.2, 18)), weight: .medium))
                    .minimumScaleFactor(0.3)
                    .multilineTextAlignment(.center)
                    .foregroundStyle(.black)
                    .padding(3)
                    .frame(width: r.width, height: r.height)
                    .background(.white, in: RoundedRectangle(cornerRadius: 6))
                    .position(x: r.midX, y: r.midY)
            }
        }
        .allowsHitTesting(false)
    }
}

// MARK: - 图像处理流水线

actor PageProcessor {
    static let shared = PageProcessor()
    private let ctx = CIContext(options: [.useSoftwareRenderer: false])
    private var cache: [String: UIImage] = [:]

    func process(_ src: UIImage, key: String, options: PageOptions) -> UIImage {
        let cacheKey = key + options.processKey
        if let hit = cache[cacheKey] { return hit }
        guard var cg = src.cgImage else { return src }

        if options.autoCrop, let cropped = SmartCrop.crop(cg) { cg = cropped }
        var ci = CIImage(cgImage: cg)
        if options.enhance { ci = Enhancer.enhance(ci) }

        guard let out = ctx.createCGImage(ci, from: ci.extent) else { return src }
        let img = UIImage(cgImage: out, scale: src.scale, orientation: src.imageOrientation)
        if cache.count > 60 { cache.removeAll() }
        cache[cacheKey] = img
        return img
    }
}

// 画质增强：降噪 → 小图 2 倍 Lanczos 放大 → 亮度锐化，线条更干净
enum Enhancer {
    static func enhance(_ input: CIImage) -> CIImage {
        let nr = CIFilter.noiseReduction()
        nr.inputImage = input; nr.noiseLevel = 0.02; nr.sharpness = 0.4
        var img = nr.outputImage ?? input
        if input.extent.width < 1400 {
            let up = CIFilter.lanczosScaleTransform()
            up.inputImage = img; up.scale = 2; up.aspectRatio = 1
            img = up.outputImage ?? img
        }
        let sh = CIFilter.sharpenLuminance()
        sh.inputImage = img; sh.sharpness = 0.5; sh.radius = 1.5
        let cc = CIFilter.colorControls()
        cc.inputImage = sh.outputImage ?? img; cc.contrast = 1.06; cc.saturation = 1.04
        return (cc.outputImage ?? img).cropped(to: img.extent)
    }
}

// 智能裁边：缩略图扫描，去掉白边/黑边，留 1% 余量
enum SmartCrop {
    static func crop(_ cg: CGImage) -> CGImage? {
        let w = 256, h = max(1, Int(Double(cg.height) / Double(cg.width) * 256))
        var px = [UInt8](repeating: 0, count: w * h)
        guard let c = CGContext(data: &px, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                space: CGColorSpaceCreateDeviceGray(), bitmapInfo: 0) else { return nil }
        c.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))

        let corners = [px[0], px[w - 1], px[(h - 1) * w], px[h * w - 1]].map(Int.init)
        let bg = corners.reduce(0, +) / 4
        func isInk(_ v: UInt8) -> Bool { abs(Int(v) - bg) > 40 }

        let minCount = max(2, w / 100)
        var top = 0, bottom = h - 1, left = 0, right = w - 1
        func rowInk(_ y: Int) -> Int { (0..<w).reduce(0) { $0 + (isInk(px[y * w + $1]) ? 1 : 0) } }
        func colInk(_ x: Int) -> Int { (0..<h).reduce(0) { $0 + (isInk(px[$1 * w + x]) ? 1 : 0) } }
        while top < bottom, rowInk(top) < minCount { top += 1 }
        while bottom > top, rowInk(bottom) < minCount { bottom -= 1 }
        while left < right, colInk(left) < minCount { left += 1 }
        while right > left, colInk(right) < minCount { right -= 1 }

        let pad = 0.01
        let sx = Double(cg.width) / Double(w), sy = Double(cg.height) / Double(h)
        var rect = CGRect(x: Double(left) * sx, y: Double(top) * sy,
                          width: Double(right - left + 1) * sx, height: Double(bottom - top + 1) * sy)
        rect = rect.insetBy(dx: -Double(cg.width) * pad, dy: -Double(cg.height) * pad)
            .intersection(CGRect(x: 0, y: 0, width: cg.width, height: cg.height))
        // 裁掉不到 2% 就不动，避免误裁
        guard rect.width * rect.height < Double(cg.width * cg.height) * 0.98 else { return nil }
        return cg.cropping(to: rect.integral)
    }
}

// MARK: - AI 上色（云端）
//
// App ──► 你自己的 Cloudflare Worker（colorize-worker.js）──► 阿里云百炼 qwen-image
// 百炼 Key 只放在 Worker 里，App 只存 Worker 地址和你自定的访问口令（钥匙串）。
// 每页首次上色约 10–30 秒、约 $0.03/张（turbo 约 $0.016/张）；结果按「页面 + 画风」存盘，同一页只花一次钱。

enum ColorStyle: String, CaseIterable, Identifiable {
    case none = "原图"
    case cel = "赛璐璐"
    case watercolor = "水彩"
    case impasto = "厚涂"
    case retro = "复古印刷"
    var id: String { rawValue }

    var caption: String {
        switch self {
        case .none:       return "不上色，保留黑白原稿"
        case .cel:        return "平涂色块、硬边阴影，像 TV 动画"
        case .watercolor: return "通透淡彩、晕染和纸纹，轻盈柔和"
        case .impasto:    return "厚涂笔触、浓郁色彩、戏剧性轮廓光"
        case .retro:      return "80 年代彩页、复古 CMYK 和网点、微黄纸"
        }
    }

    /// 色块渐变（阅读设置里的选择器用）
    var swatch: [Color] {
        switch self {
        case .none:       return [Color(white: 0.95), Color(white: 0.25)]
        case .cel:        return [Color(red: 0.36, green: 0.66, blue: 0.95), Color(red: 0.98, green: 0.62, blue: 0.55)]
        case .watercolor: return [Color(red: 0.80, green: 0.90, blue: 0.93), Color(red: 0.96, green: 0.84, blue: 0.86)]
        case .impasto:    return [Color(red: 0.55, green: 0.20, blue: 0.12), Color(red: 0.95, green: 0.65, blue: 0.25)]
        case .retro:      return [Color(red: 0.93, green: 0.86, blue: 0.70), Color(red: 0.75, green: 0.35, blue: 0.30)]
        }
    }

    private static let keep = "Colorize this black-and-white manga page. Keep every line, character, pose, panel layout and speech bubble text exactly as in the input; do not redraw, move or translate anything. Speech bubbles stay white. No added text, no watermark. Style: "

    var prompt: String? {
        switch self {
        case .none: return nil
        case .cel: return Self.keep + "modern anime cel shading, flat clean color blocks with crisp two-tone hard shadows, bright saturated TV-anime palette."
        case .watercolor: return Self.keep + "soft transparent watercolor, gentle color bleeds and paper texture, light pastel washes, airy and luminous."
        case .impasto: return Self.keep + "rich painterly thick-paint (atsunuri) digital painting, dense layered brush strokes, deep saturated colors, dramatic warm rim lighting."
        case .retro: return Self.keep + "retro 1980s printed manga color page, muted vintage CMYK palette, visible halftone dots, slightly yellowed paper."
        }
    }
}

enum ColorizeError: LocalizedError {
    case noProxy, bad(String)
    var errorDescription: String? {
        switch self {
        case .noProxy: return "先在「我的 › AI 上色」里填服务地址"
        case .bad(let m): return m
        }
    }
}

/// 结果按「页面 + 处理参数 + 画风」的 SHA256 缓存到磁盘；同一页同时请求只发一次
actor Colorizer {
    static let shared = Colorizer()
    private var inflight: [String: Task<UIImage, Error>] = [:]
    private let dir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0]
            .appendingPathComponent("colorized", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()

    func colorize(_ page: UIImage, key pageKey: String, style: ColorStyle) async throws -> UIImage {
        guard let prompt = style.prompt else { throw ColorizeError.bad("原图无需上色") }
        let key = SHA256.hash(data: Data((pageKey + style.rawValue).utf8)).map { String(format: "%02x", $0) }.joined()
        let file = dir.appendingPathComponent(key + ".png")
        if let img = UIImage(contentsOfFile: file.path) { return img }
        if let t = inflight[key] { return try await t.value }

        let task = Task<UIImage, Error> {
            guard let s = UserDefaults.standard.string(forKey: "colorProxy"), !s.isEmpty, let proxy = URL(string: s)
            else { throw ColorizeError.noProxy }
            // 本地页面没有公网地址，转成 data URI 发给 Worker（长边压到 1600，JPEG 0.85）
            guard let jpeg = Self.uploadJPEG(page) else { throw ColorizeError.bad("页面图片无法编码") }

            var req = URLRequest(url: proxy)
            req.httpMethod = "POST"
            req.timeoutInterval = 120
            req.setValue("application/json", forHTTPHeaderField: "Content-Type")
            if let token = MYZKeychain.read("colorToken"), !token.isEmpty {
                req.setValue("Bearer \(token)", forHTTPHeaderField: "Authorization")
            }
            req.httpBody = try JSONSerialization.data(withJSONObject: [
                "image": "data:image/jpeg;base64," + jpeg.base64EncodedString(),
                "prompt": prompt
            ])
            let (data, resp) = try await URLSession.shared.data(for: req)
            guard (resp as? HTTPURLResponse)?.statusCode == 200,
                  let json = try JSONSerialization.jsonObject(with: data) as? [String: Any],
                  let out = json["image"] as? String, let outURL = URL(string: out) else {
                let msg = (try? JSONSerialization.jsonObject(with: data) as? [String: Any])?["error"] as? String
                throw ColorizeError.bad(msg ?? "上色失败")
            }
            // 百炼结果链接 24 小时过期，立刻存盘
            let (imgData, _) = try await URLSession.shared.data(from: outURL)
            guard let img = UIImage(data: imgData) else { throw ColorizeError.bad("结果图片无法读取") }
            try? imgData.write(to: file)
            return img
        }
        inflight[key] = task
        defer { inflight[key] = nil }
        return try await task.value
    }

    func clearCache() {
        try? FileManager.default.removeItem(at: dir)
        try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
    }

    func cacheSize() -> Int {
        let files = (try? FileManager.default.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey])) ?? []
        return files.reduce(0) { $0 + ((try? $1.resourceValues(forKeys: [.fileSizeKey]).fileSize) ?? 0) }
    }

    private static func uploadJPEG(_ img: UIImage) -> Data? {
        let longSide = max(img.size.width, img.size.height) * img.scale
        guard longSide > 1600 else { return img.jpegData(compressionQuality: 0.85) }
        let k = 1600 / longSide
        let size = CGSize(width: img.size.width * img.scale * k, height: img.size.height * img.scale * k)
        let fmt = UIGraphicsImageRendererFormat(); fmt.scale = 1
        return UIGraphicsImageRenderer(size: size, format: fmt)
            .image { _ in img.draw(in: CGRect(origin: .zero, size: size)) }
            .jpegData(compressionQuality: 0.85)
    }
}

/// 我的 › AI 上色：服务地址 / 访问口令 / 默认画风 / 清除上色缓存
struct ColorServiceView: View {
    @AppStorage("colorProxy") private var proxy = ""
    @AppStorage("colorStyle") private var style: ColorStyle = .none
    @State private var token = MYZKeychain.read("colorToken") ?? ""
    @State private var cacheMB = 0.0
    @State private var cleared = false

    var body: some View {
        Form {
            Section {
                Picker("默认画风", selection: $style) {
                    ForEach(ColorStyle.allCases) { Text($0.rawValue).tag($0) }
                }
            } footer: { Text(style.caption) }

            Section {
                TextField("服务地址 https://…workers.dev", text: $proxy)
                    .textInputAutocapitalization(.never).autocorrectionDisabled().keyboardType(.URL)
                SecureField("访问口令", text: $token)
            } header: { Text("上色服务") } footer: {
                Text("填你部署的 Worker 地址和自定口令。百炼 Key 只在 Worker 里，不进 App。每页首次上色约 10–30 秒，之后从缓存读取。")
            }

            Section {
                LabeledContent("缓存", value: String(format: "%.1f MB", cacheMB))
                Button(cleared ? "已清除" : "清除上色缓存", role: .destructive) {
                    Task { await Colorizer.shared.clearCache(); cacheMB = 0; cleared = true }
                }
                .disabled(cacheMB == 0)
            }
        }
        .navigationTitle("AI 上色")
        .navigationBarTitleDisplayMode(.inline)
        .task { cacheMB = Double(await Colorizer.shared.cacheSize()) / 1_048_576 }
        .onDisappear { MYZKeychain.save("colorToken", token) }
    }
}

// MARK: - 文字识别（Vision，本机）

struct TextBlock: Identifiable, Hashable {
    let id = UUID()
    var source: String
    var box: CGRect            // 归一化，原点左下
    var translated: String?
}

enum TextRecognizer {
    static func recognize(_ cg: CGImage) async -> [TextBlock] {
        await Task.detached(priority: .userInitiated) {
            let req = VNRecognizeTextRequest()
            req.recognitionLevel = .accurate
            req.usesLanguageCorrection = true
            req.recognitionLanguages = ["ja-JP", "ko-KR", "zh-Hans", "zh-Hant", "en-US"]
            do { try VNImageRequestHandler(cgImage: cg).perform([req]) } catch { return [] }
            let lines = (req.results ?? []).compactMap { o -> TextBlock? in
                guard let t = o.topCandidates(1).first?.string, !t.trimmingCharacters(in: .whitespaces).isEmpty else { return nil }
                return TextBlock(source: t, box: o.boundingBox)
            }
            return merge(lines)
        }.value
    }

    // 把同一个气泡里相邻的几行合成一块
    static func merge(_ lines: [TextBlock]) -> [TextBlock] {
        var out: [TextBlock] = []
        for line in lines.sorted(by: { $0.box.maxY > $1.box.maxY }) {
            let grow = line.box.insetBy(dx: -line.box.height * 0.6, dy: -line.box.height * 0.6)
            if let i = out.firstIndex(where: { $0.box.intersects(grow) }) {
                out[i].source += "\n" + line.source
                out[i].box = out[i].box.union(line.box)
            } else {
                out.append(line)
            }
        }
        return out
    }
}

// MARK: - AI 翻译（OpenAI 兼容接口，可换成任意大模型服务）

enum MYZAITranslator {
    static var baseURL: String { UserDefaults.standard.string(forKey: "aiBaseURL") ?? "https://api.openai.com/v1" }
    static var model: String { UserDefaults.standard.string(forKey: "aiModel") ?? "gpt-4o-mini" }

    static func translate(_ blocks: [TextBlock], to lang: String) async -> [TextBlock] {
        guard !blocks.isEmpty, let key = MYZKeychain.read("aiKey"),
              let url = URL(string: baseURL + "/chat/completions") else { return blocks }
        let langName = targetLanguages.first { $0.0 == lang }?.1 ?? lang
        let numbered = blocks.enumerated().map { "\($0.offset + 1). \($0.element.source.replacingOccurrences(of: "\n", with: " "))" }.joined(separator: "\n")
        let body: [String: Any] = [
            "model": model,
            "temperature": 0.3,
            "messages": [
                ["role": "system", "content": "你是专业漫画汉化译者。把每一行台词译成\(langName)，保留语气、口癖和拟声词的味道，简短适合放进对话气泡。只返回 JSON 字符串数组，长度与输入行数一致。"],
                ["role": "user", "content": numbered]
            ]
        ]
        var req = URLRequest(url: url)
        req.httpMethod = "POST"
        req.setValue("Bearer \(key)", forHTTPHeaderField: "Authorization")
        req.setValue("application/json", forHTTPHeaderField: "Content-Type")
        req.httpBody = try? JSONSerialization.data(withJSONObject: body)

        guard let (data, _) = try? await URLSession.shared.data(for: req),
              let json = try? JSONSerialization.jsonObject(with: data) as? [String: Any],
              let content = ((json["choices"] as? [[String: Any]])?.first?["message"] as? [String: Any])?["content"] as? String,
              let start = content.firstIndex(of: "["), let end = content.lastIndex(of: "]"),
              let arr = try? JSONSerialization.jsonObject(with: Data(content[start...end].utf8)) as? [String]
        else { return blocks }

        return blocks.enumerated().map { i, b in var b = b; b.translated = i < arr.count ? arr[i] : nil; return b }
    }
}

struct AISettingsView: View {
    @AppStorage("aiBaseURL") private var baseURL = "https://api.openai.com/v1"
    @AppStorage("aiModel") private var model = "gpt-4o-mini"
    @State private var key = MYZKeychain.read("aiKey") ?? ""

    var body: some View {
        Form {
            Section {
                TextField("接口地址", text: $baseURL).textInputAutocapitalization(.never).keyboardType(.URL)
                TextField("模型", text: $model).textInputAutocapitalization(.never)
                SecureField("API Key", text: $key)
            } footer: {
                Text("支持任何 OpenAI 兼容接口（如通义千问、DeepSeek、Kimi）。Key 只保存在本机钥匙串。")
            }
        }
        .navigationTitle("AI 翻译服务")
        .onDisappear { MYZKeychain.save("aiKey", key) }
    }
}

// 1.23.250 Hark 影音：同名接口，转到 App 自己的 Keychain（带 service；侧载无钥匙串权限时退回 UserDefaults），键加 myz. 前缀
enum MYZKeychain {
    static func save(_ account: String, _ value: String) { Keychain.set(value, for: "myz." + account) }
    static func read(_ account: String) -> String? {
        guard let v = Keychain.get("myz." + account), !v.isEmpty else { return nil }
        return v
    }
}
