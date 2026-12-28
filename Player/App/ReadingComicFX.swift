import SwiftUI
import UIKit
import CoreImage
import CoreImage.CIFilterBuiltins
import Vision
import Translation
import NaturalLanguage
import CryptoKit

// MARK: - 漫画阅读器工具 1.23.186
// 画质增强 / 智能裁边 / 漫画上色（1.23.197 起 ColorUNet-Manga 端侧 AI）/ 滤镜 / 分镜 / AI 漫画翻译（Vision 端侧 OCR + Apple 本地翻译或 AI 翻译）。
// 单独通道：设置存 UserDefaults reading.fx.*，翻译结果缓存 Caches/reading-translate（JSON），不碰影视 / 音乐 / 有声书和字幕的数据。

// MARK: 设置（每本书记住）

struct ReadComicFX: Codable, Equatable {
    var enhance = false
    var autoCrop = false
    var colorize = false
    var panel = "off"          // off / precise / rough
    var filter = "none"        // none / vivid / clear / dark / hot / halftone / sepia / ink
    var intensity = 1          // 0 柔和 1 标准 2 强烈
    var translate = false
    var trSource = "auto"
    var trTarget = "zh-Hans"
    var trEngine = "local"     // local 本地翻译 / ai AI 翻译
    var tapTurn = true

    init() {}
    init(from d: Decoder) throws {
        let c = try d.container(keyedBy: CodingKeys.self)
        let z = ReadComicFX()
        enhance = (try? c.decodeIfPresent(Bool.self, forKey: .enhance)) ?? z.enhance
        autoCrop = (try? c.decodeIfPresent(Bool.self, forKey: .autoCrop)) ?? z.autoCrop
        colorize = (try? c.decodeIfPresent(Bool.self, forKey: .colorize)) ?? z.colorize
        panel = (try? c.decodeIfPresent(String.self, forKey: .panel)) ?? z.panel
        filter = (try? c.decodeIfPresent(String.self, forKey: .filter)) ?? z.filter
        intensity = (try? c.decodeIfPresent(Int.self, forKey: .intensity)) ?? z.intensity
        translate = (try? c.decodeIfPresent(Bool.self, forKey: .translate)) ?? z.translate
        trSource = (try? c.decodeIfPresent(String.self, forKey: .trSource)) ?? z.trSource
        trTarget = (try? c.decodeIfPresent(String.self, forKey: .trTarget)) ?? z.trTarget
        trEngine = (try? c.decodeIfPresent(String.self, forKey: .trEngine)) ?? z.trEngine
        tapTurn = (try? c.decodeIfPresent(Bool.self, forKey: .tapTurn)) ?? z.tapTurn
    }

    /// 影响出图的部分
    var renderSig: String { "\(enhance ? 1 : 0)\(autoCrop ? 1 : 0)\(colorize ? 1 : 0)-\(filter)-\(intensity)" }
    var trSig: String { "\(trSource)>\(trTarget)@\(trEngine)" }
    var needsRender: Bool { enhance || autoCrop || colorize || filter != "none" }
    var strength: Double { [0.55, 0.8, 1.0][max(0, min(2, intensity))] }
    var intensityName: String { ["柔和", "标准", "强烈"][max(0, min(2, intensity))] }
}

enum ReadComicFXStore {
    private static let d = UserDefaults.standard
    private static let defKey = "reading.fx.default"
    private static let bookPrefix = "reading.fx.book."

    static func global() -> ReadComicFX {
        guard let data = d.data(forKey: defKey), let f = try? JSONDecoder().decode(ReadComicFX.self, from: data) else { return ReadComicFX() }
        return f
    }
    /// (设置, 是否为这本书单独记住)
    static func load(_ id: String) -> (ReadComicFX, Bool) {
        if let data = d.data(forKey: bookPrefix + id), let f = try? JSONDecoder().decode(ReadComicFX.self, from: data) { return (f, true) }
        return (global(), false)
    }
    static func save(_ f: ReadComicFX, _ id: String) {
        if let data = try? JSONEncoder().encode(f) { d.set(data, forKey: bookPrefix + id) }
    }
    /// 应用到所有书：设为默认，清掉各书单独的设置
    static func applyAll(_ f: ReadComicFX) {
        if let data = try? JSONEncoder().encode(f) { d.set(data, forKey: defKey) }
        for k in d.dictionaryRepresentation().keys where k.hasPrefix(bookPrefix) { d.removeObject(forKey: k) }
    }
    /// 1.23.248 设置 › 漫画 改默认（不清各书单独存的）
    static func setDefault(_ f: ReadComicFX) {
        if let data = try? JSONEncoder().encode(f) { d.set(data, forKey: defKey) }
    }
    /// 恢复默认：这本书不再单独记，回到默认设置
    static func reset(_ id: String) -> ReadComicFX {
        d.removeObject(forKey: bookPrefix + id)
        return global()
    }
}

// MARK: 滤镜样式

struct ReadFilterStyle: Identifiable {
    let id: String
    let name: String
    let icon: String
    static let all: [ReadFilterStyle] = [
        .init(id: "vivid", name: "原彩", icon: "wand.and.sparkles"),
        .init(id: "clear", name: "清透日系", icon: "sun.horizon"),
        .init(id: "dark", name: "冷峻暗黑", icon: "moon.stars"),
        .init(id: "hot", name: "炽热鲜艳", icon: "flame"),
        .init(id: "halftone", name: "美漫网点", icon: "circle.grid.3x3.fill"),
        .init(id: "sepia", name: "复古怀旧", icon: "camera.filters"),
        .init(id: "ink", name: "墨色浓郁", icon: "drop"),
    ]
}

// MARK: 出图（CoreImage）

enum ReadFX {
    static let ctx = CIContext(options: [.cacheIntermediates: false])

    static func cgOf(_ img: UIImage) -> CGImage? {
        if let c = img.cgImage { return c }
        let f = UIGraphicsImageRendererFormat(); f.scale = img.scale; f.opaque = true
        return UIGraphicsImageRenderer(size: img.size, format: f).image { _ in img.draw(at: .zero) }.cgImage
    }

    /// 顺序：翻译贴字 → 裁边 → 画质增强 → 上色 / 滤镜
    static func process(_ img: UIImage, fx: ReadComicFX, overlay: ReadTrPage?, colorKey: String? = nil) -> UIImage {
        var base = img
        if let o = overlay, o.blocks.contains(where: { !$0.dst.isEmpty }) { base = ReadTrRender.draw(img, o) }
        guard fx.needsRender, let cg = cgOf(base) else { return base }
        var ci = CIImage(cgImage: cg)
        if fx.autoCrop, let r = contentRect(cg) {
            let H = CGFloat(cg.height)
            let cr = CGRect(x: r.minX, y: H - r.maxY, width: r.width, height: r.height)
            ci = ci.cropped(to: cr).transformed(by: CGAffineTransform(translationX: -cr.minX, y: -cr.minY))
        }
        if fx.enhance { ci = enhance(ci) }
        // 1.23.197 漫画上色：ColorUNet-Manga 端侧 AI 上色（模型随 app 打包；没有模型时退回旧的色调映射）
        var aiColored = false
        if fx.colorize, ReadColorize.available {
            let e0 = ci.extent.integral
            if e0.width > 0, let c0 = ctx.createCGImage(ci, from: e0), let col = ReadColorize.shared.colorize(c0, key: colorKey) {
                var ni = CIImage(cgImage: col)
                if col.width != Int(e0.width) || col.height != Int(e0.height) {
                    ni = ni.transformed(by: CGAffineTransform(scaleX: e0.width / CGFloat(col.width), y: e0.height / CGFloat(col.height)))
                }
                ci = ni
                aiColored = true
            }
        }
        if fx.filter != "none" { ci = style(ci, fx.filter, fx.strength) }
        else if fx.colorize && !aiColored { ci = style(ci, "colorize", fx.strength) }
        let ext = ci.extent.integral
        guard ext.width > 0, let out = ctx.createCGImage(ci, from: ext) else { return base }
        return UIImage(cgImage: out, scale: img.scale, orientation: .up)
    }

    static func enhance(_ ci: CIImage) -> CIImage {
        let nr = CIFilter.noiseReduction(); nr.inputImage = ci; nr.noiseLevel = 0.02; nr.sharpness = 0.4
        let sh = CIFilter.sharpenLuminance(); sh.inputImage = nr.outputImage ?? ci; sh.sharpness = 0.45; sh.radius = 1.6
        let cc = CIFilter.colorControls(); cc.inputImage = sh.outputImage ?? ci; cc.contrast = 1.06; cc.saturation = 1.05
        return (cc.outputImage ?? ci).cropped(to: ci.extent)
    }

    private static func mono(_ ci: CIImage) -> CIImage {
        let m = CIFilter.colorControls(); m.inputImage = ci; m.saturation = 0
        return m.outputImage ?? ci
    }

    private static func gradientMap(_ ci: CIImage, _ g: CIImage?) -> CIImage {
        guard let g else { return ci }
        let f = CIFilter.colorMap(); f.inputImage = mono(ci); f.gradientImage = g
        return f.outputImage ?? ci
    }

    private static func mix(_ orig: CIImage, _ styled: CIImage, _ t: Double) -> CIImage {
        let d = CIFilter.dissolveTransition(); d.inputImage = orig; d.targetImage = styled; d.time = Float(t)
        return (d.outputImage ?? styled).cropped(to: orig.extent)
    }

    static func style(_ ci: CIImage, _ id: String, _ strength: Double) -> CIImage {
        let styled: CIImage
        switch id {
        case "vivid":
            let v = CIFilter.vibrance(); v.inputImage = ci; v.amount = 0.7
            let cc = CIFilter.colorControls(); cc.inputImage = v.outputImage ?? ci; cc.saturation = 1.2; cc.contrast = 1.06
            styled = cc.outputImage ?? ci
        case "clear": styled = gradientMap(ci, Gradients.clear)
        case "dark":
            let cc = CIFilter.colorControls(); cc.inputImage = gradientMap(ci, Gradients.dark); cc.contrast = 1.15
            styled = cc.outputImage ?? ci
        case "hot": styled = gradientMap(ci, Gradients.hot)
        case "halftone":
            let pop = gradientMap(ci, Gradients.pop)
            let dots = CIFilter.dotScreen(); dots.inputImage = mono(ci); dots.width = 7; dots.sharpness = 0.6; dots.angle = 0.3
            if let dimg = dots.outputImage?.cropped(to: ci.extent) {
                let mul = CIFilter.multiplyBlendMode(); mul.inputImage = dimg; mul.backgroundImage = pop
                styled = mix(pop, mul.outputImage ?? pop, 0.35)
            } else { styled = pop }
        case "sepia":
            let s = CIFilter.sepiaTone(); s.inputImage = ci; s.intensity = 0.9
            styled = s.outputImage ?? ci
        case "ink":
            let cc = CIFilter.colorControls(); cc.inputImage = ci; cc.saturation = 0; cc.contrast = 1.35; cc.brightness = -0.02
            let us = CIFilter.unsharpMask(); us.inputImage = cc.outputImage ?? ci; us.radius = 2; us.intensity = 0.6
            styled = us.outputImage ?? ci
        case "colorize": styled = gradientMap(ci, Gradients.colorize)
        default: return ci
        }
        return mix(ci, styled.cropped(to: ci.extent), strength)
    }

    /// 亮度 → 颜色的渐变（漫画上色和几种滤镜用；不是 AI 上色）
    enum Gradients {
        static let clear = make([(0, 0x18213a), (0.3, 0x33456a), (0.55, 0x9d8574), (0.78, 0xe6cbb2), (1, 0xfdf8f0)])
        static let dark = make([(0, 0x020409), (0.4, 0x1f2b3a), (0.75, 0x7d8fa3), (1, 0xe8eef3)])
        static let hot = make([(0, 0x1c0604), (0.35, 0x7a1f12), (0.6, 0xd2602f), (0.85, 0xf6c27a), (1, 0xfff4dc)])
        static let pop = make([(0, 0x14143a), (0.4, 0xb83a4b), (0.7, 0xf2c14e), (1, 0xfffdf5)])
        static let colorize = make([(0, 0x1a1c2c), (0.25, 0x2f3b5c), (0.5, 0x7d6a64), (0.7, 0xd6b39a), (0.85, 0xf1dcc8), (1, 0xfffbf5)])

        static func make(_ stops: [(CGFloat, Int)]) -> CIImage? {
            let cs = CGColorSpaceCreateDeviceRGB()
            let colors = stops.map { s -> CGColor in
                let v = s.1
                return CGColor(colorSpace: cs, components: [CGFloat((v >> 16) & 255) / 255, CGFloat((v >> 8) & 255) / 255, CGFloat(v & 255) / 255, 1])!
            }
            var locs = stops.map { $0.0 }
            guard let g = CGGradient(colorsSpace: cs, colors: colors as CFArray, locations: &locs),
                  let c = CGContext(data: nil, width: 256, height: 1, bitsPerComponent: 8, bytesPerRow: 0, space: cs,
                                    bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
            c.drawLinearGradient(g, start: .zero, end: CGPoint(x: 256, y: 0), options: [.drawsBeforeStartLocation, .drawsAfterEndLocation])
            guard let img = c.makeImage() else { return nil }
            return CIImage(cgImage: img)
        }
    }

    // MARK: 灰度小图

    struct Gray { var buf: [UInt8]; var w: Int; var h: Int; subscript(x: Int, y: Int) -> UInt8 { buf[y * w + x] } }

    static func gray(_ cg: CGImage, maxW: Int) -> Gray? {
        let s = min(1, Double(maxW) / Double(max(1, cg.width)))
        let w = max(1, Int(Double(cg.width) * s)), h = max(1, Int(Double(cg.height) * s))
        var buf = [UInt8](repeating: 255, count: w * h)
        let ok = buf.withUnsafeMutableBytes { p -> Bool in
            guard let c = CGContext(data: p.baseAddress, width: w, height: h, bitsPerComponent: 8, bytesPerRow: w,
                                    space: CGColorSpaceCreateDeviceGray(), bitmapInfo: CGImageAlphaInfo.none.rawValue) else { return false }
            c.interpolationQuality = .medium
            c.draw(cg, in: CGRect(x: 0, y: 0, width: w, height: h))
            return true
        }
        return ok ? Gray(buf: buf, w: w, h: h) : nil
    }

    // MARK: 智能裁边（纯白 / 纯黑边）

    /// 内容区域（像素，左上为原点）；没有可裁的边返回 nil
    static func contentRect(_ cg: CGImage) -> CGRect? {
        guard let g = gray(cg, maxW: 300), g.w > 20, g.h > 20 else { return nil }
        let w = g.w, h = g.h
        var sum = 0, n = 0
        for x in 0..<w { sum += Int(g[x, 0]) + Int(g[x, h - 1]); n += 2 }
        for y in 0..<h { sum += Int(g[0, y]) + Int(g[w - 1, y]); n += 2 }
        let bg = sum / max(1, n)
        guard bg > 215 || bg < 40 else { return nil }
        func far(_ v: UInt8) -> Bool { abs(Int(v) - bg) > 50 }
        let rowTol = max(1, w / 150), colTol = max(1, h / 150)
        func rowEmpty(_ y: Int, _ x0: Int, _ x1: Int) -> Bool { var c = 0; for x in x0..<x1 where far(g[x, y]) { c += 1; if c > rowTol { return false } }; return true }
        func colEmpty(_ x: Int, _ y0: Int, _ y1: Int) -> Bool { var c = 0; for y in y0..<y1 where far(g[x, y]) { c += 1; if c > colTol { return false } }; return true }
        var top = 0, bottom = h, left = 0, right = w
        while top < h * 2 / 5 && rowEmpty(top, 0, w) { top += 1 }
        while bottom > h * 3 / 5 && rowEmpty(bottom - 1, 0, w) { bottom -= 1 }
        while left < w * 2 / 5 && colEmpty(left, top, bottom) { left += 1 }
        while right > w * 3 / 5 && colEmpty(right - 1, top, bottom) { right -= 1 }
        let removed = top + (h - bottom) + left + (w - right)
        guard removed > (w + h) / 60 else { return nil }
        top = max(0, top - 2); left = max(0, left - 2); bottom = min(h, bottom + 2); right = min(w, right + 2)
        let sx = Double(cg.width) / Double(w), sy = Double(cg.height) / Double(h)
        return CGRect(x: Double(left) * sx, y: Double(top) * sy, width: Double(right - left) * sx, height: Double(bottom - top) * sy).integral
    }

    // MARK: 分镜（XY 切分：沿留白的行 / 列把页面切成格子）

    /// 返回 0…1 的格子矩形（左上为原点），按阅读顺序
    static func panels(_ cg: CGImage, rtl: Bool, precise: Bool) -> [CGRect] {
        guard let g = gray(cg, maxW: 360), g.w > 20, g.h > 20 else { return [] }
        let w = g.w, h = g.h
        var es = 0, en = 0
        for x in 0..<w { es += Int(g[x, 0]) + Int(g[x, h - 1]); en += 2 }
        let darkBG = es / max(1, en) < 80
        var ink = [Bool](repeating: false, count: w * h)
        for i in 0..<(w * h) { let v = g.buf[i]; ink[i] = darkBG ? v > 70 : v < 215 }
        struct R { var x0, y0, x1, y1: Int }
        func rowInk(_ y: Int, _ r: R) -> Int { var c = 0; for x in r.x0..<r.x1 where ink[y * w + x] { c += 1 }; return c }
        func colInk(_ x: Int, _ r: R) -> Int { var c = 0; for y in r.y0..<r.y1 where ink[y * w + x] { c += 1 }; return c }
        func trim(_ r: R) -> R? {
            var r = r
            let tw = max(1, (r.x1 - r.x0) / 100)
            while r.y0 < r.y1 && rowInk(r.y0, r) <= tw { r.y0 += 1 }
            while r.y1 > r.y0 && rowInk(r.y1 - 1, r) <= tw { r.y1 -= 1 }
            let th = max(1, (r.y1 - r.y0) / 100)
            while r.x0 < r.x1 && colInk(r.x0, r) <= th { r.x0 += 1 }
            while r.x1 > r.x0 && colInk(r.x1 - 1, r) <= th { r.x1 -= 1 }
            return (r.x1 - r.x0 > 8 && r.y1 - r.y0 > 8) ? r : nil
        }
        func runs(_ lo: Int, _ hi: Int, minGap: Int, minLen: Int, _ gutter: (Int) -> Bool) -> [(Int, Int)] {
            var res: [(Int, Int)] = []
            var start: Int?
            var gap = 0, last = lo
            for i in lo..<hi {
                if gutter(i) {
                    gap += 1
                    if let s = start, gap >= minGap { res.append((s, last + 1)); start = nil }
                } else {
                    if start == nil { start = i }
                    gap = 0; last = i
                }
            }
            if let s = start { res.append((s, last + 1)) }
            return res.filter { $0.1 - $0.0 >= minLen }
        }
        var out: [R] = []
        let minGap = max(2, h / 140)
        func cut(_ r0: R, _ depth: Int, _ allowV: Bool) {
            guard let r = trim(r0) else { return }
            if depth < 6 {
                let tw = max(1, (r.x1 - r.x0) / 100)
                let hs = runs(r.y0, r.y1, minGap: minGap, minLen: max(6, (r.y1 - r.y0) / 16)) { rowInk($0, r) <= tw }
                if hs.count > 1 { for s in hs { cut(R(x0: r.x0, y0: s.0, x1: r.x1, y1: s.1), depth + 1, allowV) }; return }
                if allowV {
                    let th = max(1, (r.y1 - r.y0) / 100)
                    let vs = runs(r.x0, r.x1, minGap: max(2, w / 140), minLen: max(6, (r.x1 - r.x0) / 16)) { colInk($0, r) <= th }
                    if vs.count > 1 {
                        for s in (rtl ? Array(vs.reversed()) : vs) { cut(R(x0: s.0, y0: r.y0, x1: s.1, y1: r.y1), depth + 1, allowV) }
                        return
                    }
                }
            }
            out.append(r)
        }
        let full = R(x0: 0, y0: 0, x1: w, y1: h)
        cut(full, 0, precise)
        out = out.filter { Double(($0.x1 - $0.x0) * ($0.y1 - $0.y0)) > Double(w * h) * 0.015 }
        if out.count <= 1 && precise {
            cut(full, 0, false)
            out = out.filter { Double(($0.x1 - $0.x0) * ($0.y1 - $0.y0)) > Double(w * h) * 0.015 }
        }
        var rects = out.map { CGRect(x: Double($0.x0) / Double(w), y: Double($0.y0) / Double(h),
                                     width: Double($0.x1 - $0.x0) / Double(w), height: Double($0.y1 - $0.y0) / Double(h)) }
        if rects.count <= 1 {
            // 没有明显留白：按行平移，分成几条带
            let n = max(3, Int((Double(h) / Double(w) * 2).rounded()))
            let bh = 1.0 / Double(n), ov = bh * 0.08
            rects = (0..<n).map { i in
                let y0 = max(0, Double(i) * bh - ov), y1 = min(1, Double(i + 1) * bh + ov)
                return CGRect(x: 0, y: y0, width: 1, height: y1 - y0)
            }
        }
        return rects
    }
}

// MARK: - 翻译：数据

struct ReadTrBlock: Codable, Hashable {
    var x: Double, y: Double, w: Double, h: Double   // 0…1，左上为原点
    var src: String
    var dst: String = ""
    var vertical: Bool
    var bg: Double                                   // 气泡底色（灰度 0…1）
}

struct ReadTrPage: Codable {
    var blocks: [ReadTrBlock]
}

enum ReadTrCache {
    static let dir: URL = {
        let d = FileManager.default.urls(for: .cachesDirectory, in: .userDomainMask)[0].appendingPathComponent("reading-translate", isDirectory: true)
        try? FileManager.default.createDirectory(at: d, withIntermediateDirectories: true)
        return d
    }()
    static func file(_ key: String) -> URL {
        let h = SHA256.hash(data: Data(key.utf8)).map { String(format: "%02x", $0) }.joined()
        return dir.appendingPathComponent(String(h.prefix(40)) + ".json")
    }
    static func load(_ key: String) async -> ReadTrPage? {
        let u = file(key)
        return await Task.detached(priority: .utility) { () -> ReadTrPage? in
            guard let d = try? Data(contentsOf: u) else { return nil }
            guard let page = try? JSONDecoder().decode(ReadTrPage.self, from: d) else {
                try? FileManager.default.removeItem(at: u)   // 940 缓存损坏删掉，别每页反复解坏文件
                return nil
            }
            return page
        }.value
    }
    static func save(_ p: ReadTrPage, _ key: String) {
        let u = file(key)
        Task.detached(priority: .utility) {
            try? FileManager.default.createDirectory(at: dir, withIntermediateDirectories: true)
            if let d = try? JSONEncoder().encode(p) { try? d.write(to: u, options: .atomic) }
            prune940()
        }
    }

    /// 940 译文缓存上限 32MB/500 页，超了删最旧（原无上限）
    private static func prune940() {
        let fm = FileManager.default
        guard let files = try? fm.contentsOfDirectory(at: dir, includingPropertiesForKeys: [.fileSizeKey, .contentModificationDateKey]) else { return }
        var rows: [(URL, Int64, Date)] = files.compactMap { u in
            guard u.pathExtension == "json", let v = try? u.resourceValues(forKeys: [.fileSizeKey, .contentModificationDateKey]) else { return nil }
            return (u, Int64(v.fileSize ?? 0), v.contentModificationDate ?? .distantPast)
        }
        var total = rows.reduce(Int64(0)) { $0 + $1.1 }
        rows.sort { $0.2 < $1.2 }
        while total > (32 << 20) || rows.count > 500, let first = rows.first {
            try? fm.removeItem(at: first.0)
            total -= first.1
            rows.removeFirst()
        }
    }
}

// MARK: - 翻译：端侧 OCR（Vision）

enum ReadOCR {
    static let langNames: [String: String] = [
        "auto": "自动", "ja": "日语", "ko": "韩语", "en": "英语", "zh-Hans": "简体中文", "zh-Hant": "繁体中文",
        "fr": "法语", "de": "德语", "es": "西班牙语", "it": "意大利语", "pt": "葡萄牙语", "ru": "俄语", "th": "泰语", "vi": "越南语",
    ]
    static func name(_ c: String) -> String { langNames[c] ?? c }

    private static func visionLangs(_ source: String) -> [String] {
        switch source {
        case "ja": return ["ja-JP", "en-US"]
        case "ko": return ["ko-KR", "en-US"]
        case "en": return ["en-US"]
        case "zh-Hans": return ["zh-Hans", "en-US"]
        case "zh-Hant": return ["zh-Hant", "en-US"]
        case "fr": return ["fr-FR", "en-US"]
        case "de": return ["de-DE", "en-US"]
        case "es": return ["es-ES", "en-US"]
        case "it": return ["it-IT", "en-US"]
        case "pt": return ["pt-BR", "en-US"]
        case "ru": return ["ru-RU", "en-US"]
        case "th": return ["th-TH", "en-US"]
        case "vi": return ["vi-VT", "en-US"]
        default: return ["ja-JP", "ko-KR", "zh-Hans", "en-US"]
        }
    }

    static func isCJK(_ s: String) -> Bool {
        s.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) || (0x4E00...0x9FFF).contains($0.value) || (0xAC00...0xD7AF).contains($0.value) }
    }

    /// 识别文字并按气泡分组（dst 为空）
    static func recognize(_ cg0: CGImage, source: String) -> [ReadTrBlock] {
        // 940 本机原图/条漫长图直送 Vision 内存与耗时都爆：长边限 2400 再识别（坐标归一化，不受影响）
        let cg = downsample940(cg0) ?? cg0
        let req = VNRecognizeTextRequest()
        req.recognitionLevel = .accurate
        req.revision = VNRecognizeTextRequestRevision3
        req.usesLanguageCorrection = true
        req.recognitionLanguages = visionLangs(source)
        if source == "auto" { req.automaticallyDetectsLanguage = true }
        let handler = VNImageRequestHandler(cgImage: cg, options: [:])
        do { try handler.perform([req]) } catch { return [] }
        let W = Double(cg.width), H = Double(cg.height)
        struct Line { var r: CGRect; var text: String }   // 像素，左上原点
        var lines: [Line] = []
        for o in req.results ?? [] {
            guard let c = o.topCandidates(1).first, c.confidence > 0.3 else { continue }
            let t = c.string.trimmingCharacters(in: .whitespacesAndNewlines)
            let meaningful = t.unicodeScalars.filter { CharacterSet.letters.contains($0) }.count
            guard meaningful >= 1, !(t.count == 1 && !isCJK(t)) else { continue }
            let b = o.boundingBox
            lines.append(Line(r: CGRect(x: b.minX * W, y: (1 - b.maxY) * H, width: b.width * W, height: b.height * H), text: t))
        }
        guard !lines.isEmpty else { return [] }
        // 并查集：靠得近、字号相近的行归到同一个气泡
        var parent = Array(0..<lines.count)
        func find(_ i: Int) -> Int { var i = i; while parent[i] != i { parent[i] = parent[parent[i]]; i = parent[i] }; return i }
        for i in 0..<lines.count {
            let a = lines[i].r
            let ta = min(a.width, a.height)
            for j in (i + 1)..<lines.count {
                let b = lines[j].r
                let tb = min(b.width, b.height)
                guard max(ta, tb) / max(1, min(ta, tb)) < 2.2 else { continue }
                let m = max(ta, tb) * 0.7
                if a.insetBy(dx: -m, dy: -m).intersects(b) { parent[find(i)] = find(j) }
            }
        }
        var groups: [Int: [Line]] = [:]
        for i in 0..<lines.count { groups[find(i), default: []].append(lines[i]) }
        let gimg = ReadFX.gray(cg, maxW: 800)
        var blocks: [ReadTrBlock] = []
        for (_, ls) in groups {
            let tallCount = ls.filter { $0.r.height > $0.r.width * 1.5 }.count
            let vertical = tallCount * 2 > ls.count && ls.contains { isCJK($0.text) }
            let sorted = vertical
                ? ls.sorted { abs($0.r.midX - $1.r.midX) > min($0.r.width, $1.r.width) * 0.5 ? $0.r.midX > $1.r.midX : $0.r.minY < $1.r.minY }
                : ls.sorted { abs($0.r.midY - $1.r.midY) > min($0.r.height, $1.r.height) * 0.5 ? $0.r.minY < $1.r.minY : $0.r.minX < $1.r.minX }
            let cjk = sorted.contains { isCJK($0.text) }
            let text = sorted.map(\.text).joined(separator: cjk ? "" : " ")
            var u = sorted[0].r
            for l in sorted.dropFirst() { u = u.union(l.r) }
            var bg = 1.0
            if let g = gimg {
                let s = Double(g.w) / W
                let e = u.insetBy(dx: -max(4, u.width * 0.06), dy: -max(4, u.height * 0.06))
                let x0 = max(0, Int(e.minX * s)), x1 = min(g.w - 1, Int(e.maxX * s))
                let y0 = max(0, Int(e.minY * s)), y1 = min(g.h - 1, Int(e.maxY * s))
                var vals: [UInt8] = []
                if x1 > x0 && y1 > y0 {
                    for x in stride(from: x0, through: x1, by: 2) { vals.append(g[x, y0]); vals.append(g[x, y1]) }
                    for y in stride(from: y0, through: y1, by: 2) { vals.append(g[x0, y]); vals.append(g[x1, y]) }
                }
                if !vals.isEmpty { vals.sort(); bg = Double(vals[vals.count / 2]) / 255 }
            }
            blocks.append(ReadTrBlock(x: u.minX / W, y: u.minY / H, w: u.width / W, h: u.height / H, src: text, vertical: vertical, bg: bg))
        }
        // 阅读顺序大致：从上到下
        return blocks.sorted { $0.y < $1.y }
    }

    private static func downsample940(_ cg: CGImage) -> CGImage? {
        let w = cg.width, h = cg.height
        guard max(w, h) > 2400 else { return nil }
        let k = 2400.0 / Double(max(w, h))
        let nw = max(1, Int((Double(w) * k).rounded())), nh = max(1, Int((Double(h) * k).rounded()))
        guard let ctx = CGContext(data: nil, width: nw, height: nh, bitsPerComponent: 8, bytesPerRow: 0,
                                  space: CGColorSpaceCreateDeviceRGB(),
                                  bitmapInfo: CGImageAlphaInfo.premultipliedLast.rawValue) else { return nil }
        ctx.interpolationQuality = .high
        ctx.draw(cg, in: CGRect(x: 0, y: 0, width: nw, height: nh))
        return ctx.makeImage()
    }

    /// 自动时猜原文语言（系统翻译 source 为空时整批请求常失败）
    static func guess(_ texts: [String]) -> String? {
        let r = NLLanguageRecognizer()
        r.languageConstraints = [.japanese, .korean, .english, .simplifiedChinese, .traditionalChinese, .french, .german, .spanish, .russian, .thai, .vietnamese, .italian, .portuguese]
        r.processString(texts.joined(separator: "\n"))
        guard let l = r.dominantLanguage else { return nil }
        // 有假名一定是日语
        if texts.contains(where: { $0.unicodeScalars.contains { (0x3040...0x30FF).contains($0.value) } }) { return "ja" }
        return l.rawValue
    }
}

// MARK: - 翻译：贴字

enum ReadTrRender {
    static func draw(_ img: UIImage, _ page: ReadTrPage) -> UIImage {
        let f = UIGraphicsImageRendererFormat(); f.scale = img.scale; f.opaque = true
        let W = img.size.width, H = img.size.height
        return UIGraphicsImageRenderer(size: img.size, format: f).image { ctx in
            img.draw(at: .zero)
            for b in page.blocks where !b.dst.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty {
                var r = CGRect(x: b.x * W, y: b.y * H, width: b.w * W, height: b.h * H)
                let pad = min(r.width, r.height) * 0.18 + 2
                r = r.insetBy(dx: -pad, dy: -pad)
                // 竖排的窄框横着写中文太挤：适当加宽
                if b.vertical && r.width < r.height * 0.55 {
                    let nw = min(r.height * 0.55, r.width * 1.8)
                    r = r.insetBy(dx: -(nw - r.width) / 2, dy: 0)
                }
                r = r.intersection(CGRect(x: 0, y: 0, width: W, height: H))
                guard r.width > 4, r.height > 4 else { continue }
                let bg = UIColor(white: b.bg, alpha: 1)
                bg.setFill()
                UIBezierPath(roundedRect: r, cornerRadius: min(r.width, r.height) * 0.25).fill()
                let text = b.dst.trimmingCharacters(in: .whitespacesAndNewlines) as NSString
                let ps = NSMutableParagraphStyle(); ps.alignment = .center; ps.lineBreakMode = .byCharWrapping; ps.lineSpacing = 0
                let color: UIColor = b.bg > 0.5 ? .black : .white
                let inner = r.insetBy(dx: pad * 0.4, dy: pad * 0.4)
                var lo: CGFloat = 5, hi: CGFloat = max(6, min(inner.height, inner.width, 64))
                func attrs(_ s: CGFloat) -> [NSAttributedString.Key: Any] { [.font: UIFont.systemFont(ofSize: s, weight: .semibold), .foregroundColor: color, .paragraphStyle: ps] }
                func height(_ s: CGFloat) -> CGFloat {
                    text.boundingRect(with: CGSize(width: inner.width, height: .greatestFiniteMagnitude), options: [.usesLineFragmentOrigin], attributes: attrs(s), context: nil).height
                }
                for _ in 0..<12 { let mid = (lo + hi) / 2; if height(mid) <= inner.height { lo = mid } else { hi = mid } }
                let th = min(inner.height, height(lo))
                text.draw(with: CGRect(x: inner.minX, y: inner.midY - th / 2, width: inner.width, height: th + 1),
                          options: [.usesLineFragmentOrigin, .truncatesLastVisibleLine], attributes: attrs(lo), context: nil)
            }
        }
    }
}

// MARK: - 翻译：本地翻译（Apple Translation，端侧离线语言包）

/// 阅读自己的系统翻译会话，不用字幕的 TranslationBridge（单独通道）
@MainActor
final class ReadTrBroker: ObservableObject {
    @Published var config: TranslationSession.Configuration?
    private var sink: AsyncStream<Job>.Continuation?
    private var token = 0
    struct Job { let run: (TranslationSession) async -> Void }

    private func ensure(source: Locale.Language?, target: Locale.Language) {
        if config == nil || config?.source != source || config?.target != target {
            sink?.finish(); sink = nil
            config = TranslationSession.Configuration(source: source, target: target)
        } else if sink == nil {
            config?.invalidate()
        }
    }

    func serve(_ session: TranslationSession) async {
        let (stream, cont) = AsyncStream<Job>.makeStream()
        token += 1
        let t = token
        sink = cont
        for await job in stream { await job.run(session) }
        if token == t { sink = nil }
    }

    func translate(_ texts: [String], source: String?, target: String) async throws -> [String] {
        ensure(source: source.map { Locale.Language(identifier: $0) }, target: Locale.Language(identifier: target))
        for _ in 0..<100 where sink == nil { try? await Task.sleep(nanoseconds: 100_000_000) }
        guard let sink else { throw AppError.message("本地翻译没有启动") }
        let once = ResumeOnce<Result<[String], Error>?>()
        // 940 调用方取消（翻走/关翻译）立刻返回，不再挂到 120 秒超时才恢复
        let r: Result<[String], Error>? = await withTaskCancellationHandler {
            await withCheckedContinuation { c in
            once.cont = c
            let job = Job { s in
                let reqs = texts.enumerated().map { TranslationSession.Request(sourceText: $0.element, clientIdentifier: String($0.offset)) }
                do { try await s.prepareTranslation() } catch { }   // 需要时弹系统的语言包下载框
                do {
                    let rs = try await s.translations(from: reqs)
                    var out = texts
                    for x in rs { if let i = Int(x.clientIdentifier ?? ""), i < out.count { out[i] = x.targetText } }
                    once.resume(.success(out))
                } catch { once.resume(.failure(error)) }
            }
            if case .terminated = sink.yield(job) { once.resume(nil) }
            Task { @MainActor in
                try? await Task.sleep(nanoseconds: 120_000_000_000)
                once.resume(.failure(AppError.message("本地翻译超时：请到「设置 › App › 翻译」确认已下载对应语言")))
            }
            }
        } onCancel: {
            once.resume(.failure(CancellationError()))
        }
        switch r {
        case .success(let out)?: return out
        case .failure(let e)?: throw e
        case nil: throw AppError.message("本地翻译中断了")
        }
    }
}

struct ReadTranslateHost: View {
    @ObservedObject var broker: ReadTrBroker
    var body: some View {
        Color.clear.frame(width: 0, height: 0)
            .translationTask(broker.config) { session in await broker.serve(session) }
            .allowsHitTesting(false)
    }
}

enum ReadTrEngine {
    /// AI 翻译：复用 AI 翻译的接口设置（不碰字幕数据）
    static func ai(_ texts: [String], target: String) async throws -> [String] {
        guard AITranslateConfig.shared.isReady else { throw AppError.message("AI 翻译还没设置：先到 设置 › AI 翻译 填好接口和密钥，或改用本地翻译") }
        return try await AITranslator.translateBatch(texts, target: target, context: "")
    }
}
