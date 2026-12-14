import SwiftUI
import Vision
import CoreImage
import CoreImage.CIFilterBuiltins
import Translation
import Security
import CryptoKit

// 墨与纸 · 阅读器增强（与 ComicApp.swift / Importer.swift / WebDAV.swift 放在同一个 target，iOS 18+）
// 画质增强（本机 Real-ESRGAN ×4，缺模型时退回 Core Image）· 智能裁边 · ColorUNet-Manga 本机上色 · 翻译（AI 翻译 / 本地翻译）
// 1.23.256：去掉云端 Worker 上色和画风分类，两个 ONNX 模型见 MYZAIEngine.swift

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
    var colorize = false             // 1.23.256 ColorUNet-Manga 本机上色（原 colorStyle 画风）
    var translate: TranslateMode = .off
    var targetLang = "zh-Hans"
    var sourceLang = "auto"          // auto / ja / ko / en
    var processKey: String { "\(enhance)-\(autoCrop)-\(colorize)" }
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
    @State private var phase: AIPhase?
    @State private var aiError: String?
    /// 1.23.262：当前显示的图是哪一页、按哪组 AI 开关出的（彩色 / 黑白），避免切开关时彩色黑白来回跳
    @State private var shown: Shown?
    /// latest-wins：每次加载 +1，旧加载的结果不准再写回画面
    @State private var generation = 0

    struct Shown: Equatable { let page: String; let autoCrop: Bool; let colorize: Bool; let enhance: Bool; let final: Bool }
    struct LoadID: Equatable { let page: String; let options: PageOptions }

    /// 本机 AI 处理到哪一步（角标用）
    enum AIPhase: Equatable { case preparing(MYZModel), coloring, enhancing }

    var body: some View {
        Group {
            if let image {
                Image(uiImage: image).resizable().scaledToFit()
                    .overlay { TranslationOverlay(blocks: blocks) }
                    .overlay(alignment: .bottom) { aiBadge }
            } else {
                ProgressView().tint(.white).frame(maxWidth: .infinity, minHeight: 420)
            }
        }
        .scaleEffect(scale)
        .gesture(MagnifyGesture().onChanged { scale = max(1, min($0.magnification, 3)) }
                    .onEnded { _ in withAnimation(.bouncy) { scale = 1 } })
        .task(id: LoadID(page: page.key, options: options)) { await load() }   // 换页（复用的视图）也要重新加载
        // 本地翻译：系统 Translation 框架，离线
        .translationTask(translationConfig) { session in
            let reqs = blocks.map { TranslationSession.Request(sourceText: $0.source, clientIdentifier: $0.id.uuidString) }
            guard !reqs.isEmpty, let res = try? await session.translations(from: reqs) else { return }
            let map = Dictionary(res.compactMap { r in r.clientIdentifier.map { ($0, r.targetText) } }, uniquingKeysWith: { a, _ in a })
            blocks = blocks.map { var b = $0; b.translated = map[b.id.uuidString]; return b }
        }
    }

    // 「ColorUNet 上色中…」「下载模型 42%」状态角标：墨色胶囊，出错时朱红图标（原样式）
    @ViewBuilder private var aiBadge: some View {
        if options.colorize || options.enhance, let text = badgeText {
            HStack(spacing: 6) {
                if aiError != nil {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(Ink.seal)
                    Text(text).lineLimit(2)
                } else {
                    ProgressView().controlSize(.mini).tint(.white)
                    Text(text)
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

    private var badgeText: String? {
        if let aiError { return aiError }
        switch phase {
        case .preparing(let m)?:
            switch MYZModels.shared.state(m) {
            case .downloading(let p): return "下载\(m == .colorize ? "上色" : "增强")模型 \(Int(p * 100))%"
            case .verifying:          return "校验\(m == .colorize ? "上色" : "增强")模型…"
            default:                  return "准备\(m == .colorize ? "上色" : "增强")模型…"
            }
        case .coloring?:  return "上色中…"
        case .enhancing?: return "画质增强中…"
        case nil:         return nil
        }
    }

    /// 只在这次加载仍是最新的时候改画面
    private func show(_ img: UIImage, gen: Int, colorize: Bool, enhance: Bool, final: Bool, animated: Bool = true) {
        guard gen == generation, !Task.isCancelled else { return }
        if animated { withAnimation(.easeInOut(duration: 0.35)) { image = img } } else { image = img }
        shown = Shown(page: page.key, autoCrop: options.autoCrop, colorize: colorize, enhance: enhance, final: final)
    }

    private func load() async {
        generation += 1
        let gen = generation
        let item = page, opts = options
        // 1.23.262：先查 AI 结果缓存，命中直接换图，不先闪回黑白原稿
        if opts.colorize || opts.enhance, let hit = await MYZAICache.read(MYZAICache.key(item, opts)) {
            guard gen == generation, !Task.isCancelled else { return }
            show(hit, gen: gen, colorize: opts.colorize, enhance: opts.enhance, final: true, animated: image != nil)
            aiError = nil; phase = nil; blocks = []; translationConfig = nil
            await translate(hit, gen: gen)
            return
        }
        guard let src = await MYZDrive.load(item) else { return }   // 1.23.250 网盘页等下载（本机书照旧 item.load()）
        let base = await PageProcessor.shared.process(src, key: item.key, options: opts)
        guard gen == generation, !Task.isCancelled else { return }
        // 正在显示的图和新开关的「彩色/黑白」一致（同页、同裁边）就先留着，等新结果；不一致才退回原稿
        // （例：开着上色再开增强，不会先变黑白；关掉上色只留增强，立刻回黑白，不会继续显示上色图）
        let keep = shown.map { $0.page == item.key && $0.autoCrop == opts.autoCrop && $0.colorize == opts.colorize } ?? false
        if !keep || !(opts.colorize || opts.enhance) {
            show(base, gen: gen, colorize: false, enhance: false, final: !(opts.colorize || opts.enhance), animated: image != nil)
        }
        blocks = []
        translationConfig = nil
        aiError = nil
        phase = nil

        // 上色 / 增强和翻译同时进行；文字在黑白原稿上识别更准，坐标是归一化的，套到处理后的图上一样对得上
        async let processed = runAI(base: base, opts: opts, gen: gen)
        await translate(base, gen: gen)

        if let p = await processed {
            show(p, gen: gen, colorize: opts.colorize, enhance: opts.enhance, final: true)
        }
        if gen == generation, !Task.isCancelled { withAnimation { phase = nil } }
    }

    private func translate(_ img: UIImage, gen: Int) async {
        let opts = options
        guard opts.translate != .off, let cg = img.cgImage else { blocks = []; translationConfig = nil; return }
        let found = await TextRecognizer.recognize(cg)
        guard gen == generation, !Task.isCancelled else { return }
        switch opts.translate {
        case .ai:
            let b = await MYZAITranslator.translate(found, to: opts.targetLang)
            if gen == generation, !Task.isCancelled { blocks = b }
        case .local:
            blocks = found
            translationConfig = .init(source: opts.sourceLang == "auto" ? nil : Locale.Language(identifier: opts.sourceLang),
                                     target: Locale.Language(identifier: opts.targetLang))
        case .off: break
        }
    }

    /// 本机 AI：上色（ColorUNet）→ 增强（Real-ESRGAN，原图分辨率）；模型第一次用时下载。页面离开 / 开关变了即中止。
    /// 管线只看这次加载拍下的 opts：只开增强 = 原稿（黑白）直接增强，绝不经过上色；两个都开才 上色→增强。
    private func runAI(base: UIImage, opts: PageOptions, gen: Int) async -> UIImage? {
        let item = page
        guard opts.colorize || opts.enhance else { return nil }
        let key = MYZAICache.key(item, opts)
        guard let baseCG = base.cgImage else { return nil }
        let orientation = base.imageOrientation
        let models = MYZModels.shared
        var cacheable = true
        func live() -> Bool { gen == generation && !Task.isCancelled }

        // 增强要原图分辨率（网盘页阅读时按 2600px 降采样过）；只上色时模型本身限 1600px，用显示图即可
        var work = baseCG
        var sourceLong = max(baseCG.width, baseCG.height)
        if opts.enhance, let full = await MYZDrive.loadFull(item)?.cgImage, max(full.width, full.height) > sourceLong, !Task.isCancelled {
            // 和显示图同样裁边（不进 PageProcessor 的内存缓存，原图太大）
            let crop = opts.autoCrop
            let cg = await Task.detached(priority: .userInitiated) { crop ? (SmartCrop.crop(full) ?? full) : full }.value
            work = cg; sourceLong = max(cg.width, cg.height)
        }
        if !live() { return nil }

        // 1. 上色（只有开了上色才跑）
        if opts.colorize {
            phase = .preparing(.colorize)
            do {
                let url = try await models.ensure(.colorize)
                if !live() { return nil }
                phase = .coloring
                let input = work, enhanceNext = opts.enhance
                guard let r = await MYZAI.shared.perform({ c -> CGImage in
                    let col = try MYZAI.shared.colorize(input, model: url, cancel: c)
                    // 只上色：套回原稿亮度保持线条清晰；接着要增强的话直接用上色图
                    return enhanceNext ? col : (MYZAI.shared.lumaMerge(base: input, color: col) ?? col)
                }) else { return nil }
                if !live() { return nil }
                switch r {
                case .success(let cg):
                    work = cg
                    // 两个都开：先把上色结果给用户看着，等增强
                    if opts.enhance {
                        show(UIImage(cgImage: cg, scale: 1, orientation: orientation), gen: gen, colorize: true, enhance: false, final: false)
                    }
                case .failure(let e):
                    aiError = "上色失败：\(e.localizedDescription)"; cacheable = false
                }
            } catch {
                if !live() { return nil }
                aiError = error.localizedDescription; cacheable = false
            }
        }
        if !live() { return nil }

        // 2. 画质增强（只开增强时 work 就是原稿）
        if opts.enhance {
            phase = .preparing(.enhance)
            var done = false
            if !MYZModels.isInstalled(.enhance) {
                // 模型还没下好：先给 Core Image 基础增强看着
                if let ci = await PageProcessor.shared.ciEnhance(work), live() {
                    show(UIImage(cgImage: ci, scale: 1, orientation: orientation), gen: gen, colorize: opts.colorize && cacheable, enhance: true, final: false)
                }
            }
            do {
                let url = try await models.ensure(.enhance)
                if !live() { return nil }
                phase = .enhancing
                let input = work, long = sourceLong
                guard let r = await MYZAI.shared.perform({ c in try MYZAI.shared.enhance(input, model: url, sourceLong: long, cancel: c) }) else { return nil }
                if !live() { return nil }
                switch r {
                case .success(let cg): work = cg; done = true
                case .failure(let e): if aiError == nil { aiError = "AI 增强失败，已用基础增强：\(e.localizedDescription)" }
                }
            } catch {
                if !live() { return nil }
                if aiError == nil { aiError = "\(error.localizedDescription)，已用基础增强" }
            }
            if !done {
                cacheable = false
                if let ci = await PageProcessor.shared.ciEnhance(work) { work = ci }
            }
        }
        if !live() { return nil }

        let out = UIImage(cgImage: work, scale: 1, orientation: orientation)
        if cacheable { MYZAICache.write(out, key: key) }
        return out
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
        let cacheKey = key + "-\(options.autoCrop)"
        if let hit = cache[cacheKey] { return hit }
        guard var cg = src.cgImage else { return src }

        // 1.23.256：这里只裁边；画质增强 / 上色在 PageView.runAI（本机模型，后台）
        if options.autoCrop, let cropped = SmartCrop.crop(cg) { cg = cropped }
        let img = UIImage(cgImage: cg, scale: src.scale, orientation: src.imageOrientation)
        if cache.count > 60 { cache.removeAll() }
        cache[cacheKey] = img
        return img
    }

    /// Core Image 基础增强：Real-ESRGAN 模型没下好 / 跑失败时的退路
    func ciEnhance(_ cg: CGImage) -> CGImage? {
        let ci = Enhancer.enhance(CIImage(cgImage: cg))
        return ctx.createCGImage(ci, from: ci.extent)
    }
}

// 基础画质增强（Core Image，Real-ESRGAN 的退路）：降噪 → 小图 2 倍 Lanczos 放大 → 亮度锐化，线条更干净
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

// MARK: - 我的 › AI 上色：本机模型状态 / 下载 / 清除缓存（1.23.256 起不再有服务地址和口令）

struct ColorServiceView: View {
    @State private var cacheBytes: Int64 = 0
    @State private var cleared = false
    private var models: MYZModels { MYZModels.shared }

    var body: some View {
        Form {
            ForEach(MYZModel.allCases) { m in
                Section {
                    LabeledContent("状态", value: stateText(m))
                    LabeledContent("大小", value: ByteCountFormatter.string(fromByteCount: m.size, countStyle: .file))
                    switch models.state(m) {
                    case .ready:
                        Button("删除模型", role: .destructive) { models.delete(m) }
                    case .downloading, .verifying:
                        HStack { ProgressView(value: progress(m)); Text("\(Int(progress(m) * 100))%").monospacedDigit().foregroundStyle(.secondary) }
                    case .missing, .failed:
                        Button("下载模型") { models.start(m) }
                    }
                } header: { Text(m.title) } footer: {
                    Text(m == .colorize
                         ? "在本机离线给黑白漫画上色，阅读器里打开「漫画上色」时自动下载。\(m.license)"
                         : "阅读器里打开「画质增强」时自动下载，按原图分辨率放大去噪；没下好或失败时用基础增强。\(m.license)")
                }
            }

            Section {
                LabeledContent("处理结果缓存", value: ByteCountFormatter.string(fromByteCount: cacheBytes, countStyle: .file))
                Button(cleared ? "已清除" : "清除上色与增强缓存", role: .destructive) {
                    MYZAICache.clear(); cacheBytes = 0; cleared = true
                }
                .disabled(cacheBytes == 0)
            } footer: { Text("每页处理一次后存成 JPEG，再翻到这页直接读取。模型存在缓存目录，系统空间不足时可能被清掉，届时会重新下载。") }
        }
        .navigationTitle("AI 上色")
        .navigationBarTitleDisplayMode(.inline)
        .task {
            models.refresh()
            cacheBytes = await Task.detached(priority: .utility) { MYZAICache.size() }.value
        }
    }

    private func progress(_ m: MYZModel) -> Double {
        if case .downloading(let p) = models.state(m) { return p }
        return models.state(m) == .verifying ? 1 : 0
    }

    private func stateText(_ m: MYZModel) -> String {
        switch models.state(m) {
        case .missing:            return "未下载"
        case .downloading(let p): return "下载中 \(Int(p * 100))%"
        case .verifying:          return "校验中…"
        case .ready:              return "已就绪"
        case .failed(let e):      return e
        }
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
