import SwiftUI
import AVFoundation
import CoreText
import UniformTypeIdentifiers

/// User-adjustable look of text subtitles (SRT/VTT and plain embedded text tracks).
/// 888：ASS 只被字号缩放（MPV sub-scale），其余样式保留自带；开「忽略自带位置」时
/// MPV sub-ass-override=force 会用本页样式覆盖 ASS。图形字幕（PGS/VobSub/SUP）是图片，
/// 颜色/字体/描边/背景对它无效，字号至多整体缩放——UI footer 明说，不假动。
final class SubtitleStyle: ObservableObject {
    /// 888 字号统一范围：设置页与播放页同为 50...300（旧设置页上限 200 与播放页 300 不一致）
    static let scaleRange888: ClosedRange<Double> = 50...300
    /// 888 恢复默认的位置（旧版 reset() 不动位置、设置页另设 95，两处不一致）
    static let defaultPosition888: Double = 95
    /// 888 「系统默认」实际是苹方（VLC/MPV 无字体名时中文易缺字），标签明说；
    /// 苹果内核例外：不下发字体名，用真系统字体。
    static let defaultFontLabel888 = "默认（苹方）"
    /// 888 VLC 重建状态/失败说明，由 VLCEngine 写、样式编辑器与设置页显示（不静默假成功）
    @Published var vlcNote888: String?
    static let shared = SubtitleStyle()
    private let d = UserDefaults.standard

    /// 0xRRGGBB
    @Published var color: Int { didSet { d.set(color, forKey: "subStyle.color") } }
    /// 50 ... 300 (%)，888 didSet clamp：旧存档/外部写入超范围也不进引擎
    @Published var scale: Double { didSet {
        let c = min(Self.scaleRange888.upperBound, max(Self.scaleRange888.lowerBound, scale))
        if c != scale { scale = c }
        d.set(scale, forKey: "subStyle.scale")
    } }
    /// 0 常规, 1 中粗, 2 粗, 3 特粗. 888 明说塌缩：播放内核只有粗/不粗两档（粗起加粗，
    /// 中粗=常规、特粗=粗），四档只对 AI 字幕全生效——UI caption 写明，不假动。
    @Published var weight: Int { didSet {
        let c = max(0, min(3, weight)); if c != weight { weight = c }
        d.set(weight, forKey: "subStyle.weight")
    } }
    var bold: Bool { weight >= 2 }
    static let weightNames = ["常规", "中粗", "粗", "特粗"]
    static let outlineNames = ["无", "细", "中", "粗"]
    /// 0 none, 1 thin, 2 normal, 3 thick（苹果内核只有无/投影/描边三档，中=粗，UI 明说）
    @Published var outline: Int { didSet {
        let c = max(0, min(3, outline)); if c != outline { outline = c }
        d.set(outline, forKey: "subStyle.outline")
    } }
    @Published var background: Bool { didSet { d.set(background, forKey: "subStyle.bg") } }
    /// 0 ... 1
    @Published var backgroundOpacity: Double { didSet {
        let c = max(0, min(1, backgroundOpacity)); if c != backgroundOpacity { backgroundOpacity = c }
        d.set(backgroundOpacity, forKey: "subStyle.bgOpacity")
    } }
    /// font family name, "" = 默认苹方（888 标签明说；苹果内核不下发字体名用真系统字体）
    @Published var font: String { didSet { d.set(font, forKey: "subStyle.font") } }
    @Published var importedFamilies: [String] = []
    /// mpv sub-pos: 100 = bottom edge, 0 = top. Changed by two-finger vertical drag in the player.
    @Published var position: Double { didSet {
        let c = max(0, min(100, position)); if c != position { position = c }
        d.set(position, forKey: "subStyle.pos")
    } }
    /// Ignore the subtitle file's own placement ({\an8} / ASS styles) so the position above always applies.
    @Published var forcePosition: Bool { didSet { d.set(forcePosition, forKey: "subStyle.forcePos") } }

    static let curatedFonts: [(String, String)] = [
        ("苹方", "PingFang SC"), ("黑体", "Heiti SC"), ("宋体", "Songti SC"), ("楷体", "Kaiti SC"), ("圆体", "Yuanti SC"),
        ("翩翩体", "HanziPen SC"), ("冬青黑体", "Hiragino Sans GB"), ("Helvetica Neue", "Helvetica Neue"),
        ("Avenir Next", "Avenir Next"), ("Georgia", "Georgia"), ("Menlo", "Menlo")
    ]

    private init() {
        color = d.object(forKey: "subStyle.color") as? Int ?? 0xFFFFFF
        // 888 init 不走 didSet，旧存档超范围在这里 clamp
        scale = min(Self.scaleRange888.upperBound, max(Self.scaleRange888.lowerBound,
                      d.object(forKey: "subStyle.scale") as? Double ?? 100))
        weight = max(0, min(3, d.object(forKey: "subStyle.weight") as? Int ?? ((d.object(forKey: "subStyle.bold") as? Bool ?? false) ? 2 : 0)))
        outline = max(0, min(3, d.object(forKey: "subStyle.outline") as? Int ?? 2))
        background = d.object(forKey: "subStyle.bg") as? Bool ?? false
        backgroundOpacity = max(0, min(1, d.object(forKey: "subStyle.bgOpacity") as? Double ?? 0.5))
        font = d.string(forKey: "subStyle.font") ?? ""
        position = max(0, min(100, (d.object(forKey: "subStyle.pos") as? Double) ?? Self.defaultPosition888))
        forcePosition = d.bool(forKey: "subStyle.forcePos")
        registerImportedFonts()
    }

    var swiftUIColor: Color {
        Color(red: Double((color >> 16) & 0xFF) / 255, green: Double((color >> 8) & 0xFF) / 255, blue: Double(color & 0xFF) / 255)
    }

    /// Fonts installed on this device worth offering, plus fonts the user imported.
    var availableFonts: [(String, String)] {
        let installed = Set(UIFont.familyNames)
        var list = Self.curatedFonts.filter { installed.contains($0.1) }
        for f in importedFamilies where !list.contains(where: { $0.1 == f }) { list.append((f, f)) }
        return list
    }

    // MARK: VLC（freetype 选项只在建 VLCMediaPlayer 实例时读，播放中改样式靠重建实例，见 Engines VLCEngine）

    /// 整数档位：高百分比区相邻 10% 可能同档（如 280/290 同为 6），同档不重建也不假装变了
    var vlcRelFontSize: Int { max(4, min(40, Int((16.0 / (scale / 100)).rounded()))) }
    var vlcOutline: Int { [0, 2, 4, 6][max(0, min(3, outline))] }
    var vlcFontName: String { font.isEmpty ? "PingFang SC" : font }

    /// Options for a VLCMediaPlayer instance (freetype renderer).
    var vlcOptions: [String] {
        var o = [
            "--freetype-color=\(color)",
            "--freetype-rel-fontsize=\(vlcRelFontSize)",
            "--freetype-font=\(vlcFontName)",
            "--freetype-outline-thickness=\(vlcOutline)",
            "--freetype-outline-color=0",
            "--freetype-background-color=0",
            "--freetype-background-opacity=\(background ? Int(backgroundOpacity * 255) : 0)",
        ]
        if bold { o.append("--freetype-bold") } else { o.append("--no-freetype-bold") }
        return o
    }

    // MARK: AVPlayer

    var avTextStyleRules: [AVTextStyleRule] {
        let r = Double((color >> 16) & 0xFF) / 255, g = Double((color >> 8) & 0xFF) / 255, b = Double(color & 0xFF) / 255
        var attrs: [String: Any] = [
            kCMTextMarkupAttribute_ForegroundColorARGB as String: [1.0, r, g, b],
            kCMTextMarkupAttribute_RelativeFontSize as String: scale,
            kCMTextMarkupAttribute_BoldStyle as String: bold,
            // 888 苹果内核只有三档：无 / 投影（细）/ 描边（中、粗同档，UI 明说）；旧映射细=中同为投影
            kCMTextMarkupAttribute_CharacterEdgeStyle as String: outline == 0 ? kCMTextMarkupCharacterEdgeStyle_None
                : (outline == 1 ? kCMTextMarkupCharacterEdgeStyle_DropShadow : kCMTextMarkupCharacterEdgeStyle_Uniform),
        ]
        if !font.isEmpty { attrs[kCMTextMarkupAttribute_FontFamilyName as String] = font }
        attrs[kCMTextMarkupAttribute_BackgroundColorARGB as String] = [background ? backgroundOpacity : 0.0, 0.0, 0.0, 0.0]
        return AVTextStyleRule.textStyleRules(fromPropertyList: [attrs]) ?? []
    }

    // MARK: Imported fonts

    static var fontsDir: URL {
        let u = FileManager.default.urls(for: .applicationSupportDirectory, in: .userDomainMask)[0].appendingPathComponent("Fonts", isDirectory: true)
        try? FileManager.default.createDirectory(at: u, withIntermediateDirectories: true)
        return u
    }

    private func families(in url: URL) -> [String] {
        let descs = (CTFontManagerCreateFontDescriptorsFromURL(url as CFURL) as? [CTFontDescriptor]) ?? []
        return descs.compactMap { CTFontDescriptorCopyAttribute($0, kCTFontFamilyNameAttribute) as? String }
    }

    func registerImportedFonts() {
        let files = (try? FileManager.default.contentsOfDirectory(at: Self.fontsDir, includingPropertiesForKeys: nil)) ?? []
        var fams: [String] = []
        for f in files where !f.lastPathComponent.hasPrefix(".tmp881-") {
            CTFontManagerRegisterFontsForURL(f as CFURL, .process, nil)
            fams.append(contentsOf: families(in: f))
        }
        importedFamilies = Array(Set(fams)).sorted()
    }

    /// 881 先拷临时文件并校验能识别、成功才替换旧文件；失败旧字体原样保留。
    /// nonisolated 供后台复制，不冻主线程。返回字体族名。
    nonisolated static func importFontFile881(_ src: URL) throws -> String {
        let name = src.lastPathComponent
        guard ["ttf", "otf", "ttc"].contains(src.pathExtension.lowercased()) else {
            throw NSError(domain: "Font", code: 2,
                          userInfo: [NSLocalizedDescriptionKey: "\(name)：不支持的字体格式（仅 ttf / otf / ttc）"])
        }
        let access = src.startAccessingSecurityScopedResource()
        defer { if access { src.stopAccessingSecurityScopedResource() } }
        let fm = FileManager.default
        let dir = fontsDir
        let tmp = dir.appendingPathComponent(".tmp881-" + UUID().uuidString + "." + src.pathExtension.lowercased())
        defer { try? fm.removeItem(at: tmp) }
        do { try fm.copyItem(at: src, to: tmp) } catch {
            throw NSError(domain: "Font", code: 3,
                          userInfo: [NSLocalizedDescriptionKey: "\(name)：复制失败（\(error.localizedDescription)）"])
        }
        let descs = (CTFontManagerCreateFontDescriptorsFromURL(tmp as CFURL) as? [CTFontDescriptor]) ?? []
        let fams = descs.compactMap { CTFontDescriptorCopyAttribute($0, kCTFontFamilyNameAttribute) as? String }
        guard let fam = fams.first else {
            throw NSError(domain: "Font", code: 1,
                          userInfo: [NSLocalizedDescriptionKey: "\(name)：无法识别这个字体文件"])
        }
        let dst = dir.appendingPathComponent(name)
        do {
            if fm.fileExists(atPath: dst.path) {
                _ = try fm.replaceItemAt(dst, withItemAt: tmp)
            } else {
                try fm.moveItem(at: tmp, to: dst)
            }
        } catch {
            throw NSError(domain: "Font", code: 4,
                          userInfo: [NSLocalizedDescriptionKey: "\(name)：保存失败（\(error.localizedDescription)）"])
        }
        CTFontManagerRegisterFontsForURL(dst as CFURL, .process, nil)
        return fam
    }

    /// Copies a .ttf/.otf/.ttc into the app and registers it. Returns the family name.
    /// 同步版保留给设置页等既有调用；881 改走临时文件校验后替换，失败不毁旧字体。
    @discardableResult
    func importFont(_ src: URL) throws -> String {
        let fam = try Self.importFontFile881(src)
        registerImportedFonts()
        font = fam
        return fam
    }

    /// 881 多选字体后台逐个导入：返回逐个结果文案，最后一行明说当前生效字体；
    /// 全部失败时当前字体不变并明说。
    @MainActor func importFonts881(_ urls: [URL]) async -> (message: String, hasFailure: Bool) {
        var lines: [String] = []
        var lastOK: String? = nil
        var hasFailure = false
        for u in urls {
            do {
                let fam = try await Task.detached(priority: .userInitiated) {
                    try Self.importFontFile881(u)
                }.value
                registerImportedFonts()
                font = fam
                lastOK = fam
                lines.append("\(u.lastPathComponent)：已导入「\(fam)」")
            } catch {
                hasFailure = true
                lines.append(error.localizedDescription)
            }
        }
        if let lastOK {
            lines.append("当前生效字体：\(lastOK)")
        } else if !urls.isEmpty {
            lines.append("没有字体导入成功，当前字体不变")
        }
        return (lines.joined(separator: "\n"), hasFailure)
    }

    /// 888 恢复默认含位置/忽略位置，设置页与播放页共用同一份（旧版位置靠设置页另设 95）
    func reset() {
        color = 0xFFFFFF; scale = 100; weight = 0; outline = 2; background = false; backgroundOpacity = 0.5; font = ""
        position = Self.defaultPosition888; forcePosition = false
    }

    /// 888 样式页统一说明：适用范围与各内核塌缩/代价明说，不让滑杆假动
    static let styleFooter888 = "文本字幕（SRT / VTT / 内封文本轨）全生效。ASS 只被字号缩放、保留自带字体颜色（开「忽略自带位置」后 MPV 用本页样式覆盖）；PGS / VobSub / SUP 图形字幕是图片，颜色/字体/描边/背景无效，字号至多整体缩放。粗细在播放内核只有常规/粗两档（中粗=常规、特粗=粗），四档只对 AI 字幕全生效。苹果内核描边只有无/投影/描边三档（中=粗）。MPV 开背景时描边改为阴影。VLC 改样式需重建播放实例：画面短暂黑屏/缓冲，进度与音轨/字幕轨保留。"

    /// 888 预览字体与引擎一致：默认即苹方（旧预览用系统字体，与 VLC/MPV 实际不符）；
    /// 粗细按引擎两档（bold 开关），不按 AI 四档演
    func previewFont888(size: Double) -> Font {
        let name = font.isEmpty ? "PingFang SC" : font
        return .custom(name, size: size).weight(bold ? .bold : .regular)
    }
}

extension UTType {
    static let fontFiles: [UTType] = [UTType(filenameExtension: "ttf"), UTType(filenameExtension: "otf"), UTType(filenameExtension: "ttc"), .font].compactMap { $0 }
}

/// Style editor, used in the player's subtitle sheet and in Settings.
struct SubtitleStyleEditor: View {
    /// 851 字幕位置只 MPV 内核有效（sub-pos）；设置页无播放上下文默认可用并标注仅 MPV，
    /// 播放页非 MPV 时传 false 禁用滑杆，不让数值假动
    var positionEnabled851 = true
    @ObservedObject var style = SubtitleStyle.shared
    @State private var importing = false
    @State private var importingBusy881 = false
    @State private var importError: String?
    @State private var importHasFailure881 = false

    var body: some View {
        Section {
            preview
            ColorSlider(color: $style.color)
            FillSlider(title: "字幕大小", value: $style.scale, range: SubtitleStyle.scaleRange888, step: 10) { "\(Int($0))%" }
            FillSlider(title: "粗细", value: Binding(get: { Double(style.weight) }, set: { style.weight = Int($0.rounded()) }),
                       range: 0...3, step: 1) { SubtitleStyle.weightNames[max(0, min(3, Int($0.rounded())))] }
            Text("播放内核粗细只有常规/粗两档（中粗=常规、特粗=粗）；四档只对 AI 字幕全生效")
                .font(.system(size: 13)).foregroundStyle(.secondary)
            FillSlider(title: "描边", value: Binding(get: { Double(style.outline) }, set: { style.outline = Int($0.rounded()) }),
                       range: 0...3, step: 1) { SubtitleStyle.outlineNames[max(0, min(3, Int($0.rounded())))] }
            Toggle("字幕背景", isOn: $style.background)
            FillSlider(title: positionEnabled851 ? "字幕位置（仅 MPV）" : "字幕位置（当前内核不支持）",
                       value: $style.position, range: 0...100, step: 1) { $0 >= 99.5 ? "底部" : $0 <= 0.5 ? "顶部" : "\(Int($0))%" }
                .disabled(!positionEnabled851)
                .opacity(positionEnabled851 ? 1 : 0.4)
            Toggle("忽略字幕自带位置（仅 MPV）", isOn: $style.forcePosition)
                .disabled(!positionEnabled851)
                .opacity(positionEnabled851 ? 1 : 0.4)
            if style.background {
                FillSlider(title: "背景不透明度", value: $style.backgroundOpacity, range: 0.1...1, step: 0.05) { "\(Int(($0 * 100).rounded()))%" }
            }
            Picker("字体", selection: $style.font) {
                Text(SubtitleStyle.defaultFontLabel888).tag("")
                ForEach(style.availableFonts, id: \.1) { Text($0.0).font(.custom($0.1, size: 15)).tag($0.1) }
            }
            Button { importing = true } label: {
                Label(importingBusy881 ? "导入字体中…" : "导入字体（.ttf / .otf）…", systemImage: "textformat")
            }
            .disabled(importingBusy881)
            if let importError {
                Text(importError).font(.system(size: 13))
                    .foregroundStyle(importHasFailure881 ? .red : .secondary)
            }
            Button("恢复默认样式", role: .destructive) { style.reset() }
        } header: { Text("字幕样式") } footer: {
            // 888 VLC 重建状态/失败明说在最前，下面是统一适用范围说明
            if let note = style.vlcNote888 {
                Text(note).foregroundStyle(.orange)
            }
            Text(SubtitleStyle.styleFooter888)
        }
        .fileImporter(isPresented: $importing, allowedContentTypes: UTType.fontFiles, allowsMultipleSelection: true) { r in
            switch r {
            case .success(let urls):
                guard !urls.isEmpty, !importingBusy881 else { return }
                importingBusy881 = true
                Task { @MainActor in
                    let out = await style.importFonts881(urls)
                    importError = out.message
                    importHasFailure881 = out.hasFailure
                    importingBusy881 = false
                }
            case .failure(let e):
                // 881 用户取消静默；真失败明说
                if !isSubtitleImportCancel881(e) {
                    importError = "导入失败：\(e.localizedDescription)"
                    importHasFailure881 = true
                }
            }
        }
    }

    private var preview: some View {
        // 888 预览字号封顶并让预览框随之长高：旧版 300% 时 54pt 塞 90pt 框被裁、50% 时 9pt 看不清
        let base = max(11.0, min(40.0, 16.0 * style.scale / 100))
        let stroke = [0.0, 0.8, 1.5, 2.5][max(0, min(3, style.outline))]
        // 888 预览位置跟随滑杆（仅 MPV 真生效，滑杆标题已标）；旧版恒居中
        let align: Alignment = style.position < 33 ? .top : (style.position > 66 ? .bottom : .center)
        return ZStack(alignment: align) {
            LinearGradient(colors: [.gray.opacity(0.6), .black], startPoint: .top, endPoint: .bottom)
            Text("字幕预览 Subtitle Preview")
                .font(style.previewFont888(size: base))
                .foregroundStyle(style.swiftUIColor)
                .shadow(color: .black, radius: stroke)
                .shadow(color: .black, radius: stroke)
                .lineLimit(2)
                .minimumScaleFactor(0.6)
                .multilineTextAlignment(.center)
                .padding(.horizontal, 8).padding(.vertical, 3)
                .background(style.background ? Color.black.opacity(style.backgroundOpacity) : .clear, in: RoundedRectangle(cornerRadius: 4))
                .padding(.vertical, 8)
        }
        .frame(height: max(90.0, base * 2.8))
        .clipShape(RoundedRectangle(cornerRadius: 10))
        .listRowInsets(EdgeInsets(top: 8, leading: 8, bottom: 8, trailing: 8))
    }
}

/// Thin, flat progress bar (no glass). Grows slightly while dragging.
struct ThinScrubber: View {
    var value: Float
    var onChanged: (Float) -> Void
    var onEnded: (Float) -> Void
    @State private var dragging = false

    var body: some View {
        GeometryReader { geo in
            let w = max(1, geo.size.width)
            let v = CGFloat(max(0, min(1, value)))
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.28)).frame(height: dragging ? 6 : 3)
                Capsule().fill(Color.white).frame(width: w * v, height: dragging ? 6 : 3)
                Circle().fill(Color.white).frame(width: dragging ? 16 : 10, height: dragging ? 16 : 10)
                    .shadow(color: .black.opacity(0.4), radius: 2)
                    .offset(x: w * v - (dragging ? 8 : 5))
            }
            .frame(height: 28)
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { g in
                    if !dragging { withAnimation(.easeOut(duration: 0.12)) { dragging = true } }
                    onChanged(Float(max(0, min(1, g.location.x / w))))
                }
                .onEnded { g in
                    withAnimation(.easeOut(duration: 0.12)) { dragging = false }
                    onEnded(Float(max(0, min(1, g.location.x / w))))
                })
        }
        .frame(height: 28)
    }
}


/// Capsule slider that fills from the left as you drag right: title on the left, value on the right.
struct FillSlider: View {
    let title: String
    @Binding var value: Double
    let range: ClosedRange<Double>
    var step: Double = 0
    let label: (Double) -> String
    @State private var dragging = false
    @Environment(\.colorScheme) private var scheme942   // 942 白底页（设置/播放页字幕样式）滑杆翻深色轨

    private var frac: Double { (value - range.lowerBound) / (range.upperBound - range.lowerBound) }

    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(scheme942 == .light ? Color.black.opacity(0.08) : Color.white.opacity(0.12))
                Capsule().fill(scheme942 == .light ? Color.black.opacity(dragging ? 0.85 : 0.72) : Color.white.opacity(dragging ? 0.95 : 0.85))
                    .frame(width: max(g.size.height, g.size.width * frac))
                HStack {
                    Text(title)
                    Spacer()
                    Text(label(value)).monospacedDigit()
                }
                .font(.system(size: 15, weight: .medium))
                .padding(.horizontal, 16)
                .foregroundStyle(scheme942 == .light ? Color.white : Color.white)
                .blendMode(.difference)   // 942 深轨白字/浅轨经 difference 显深字，两底都可读
            }
            .compositingGroup()
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0)
                .onChanged { v in
                    dragging = true
                    let f = max(0, min(1, v.location.x / max(1, g.size.width)))
                    var nv = range.lowerBound + f * (range.upperBound - range.lowerBound)
                    if step > 0 { nv = (nv / step).rounded() * step }
                    nv = max(range.lowerBound, min(range.upperBound, nv))
                    if nv != value {
                        value = nv
                        if step > 0 { UISelectionFeedbackGenerator().selectionChanged() }
                    }
                }
                .onEnded { _ in dragging = false })
        }
        .frame(height: 44)
        .animation(.interactiveSpring(response: 0.2), value: value)
        .accessibilityElement()
        .accessibilityLabel(title)
        .accessibilityValue(label(value))
        .accessibilityAdjustableAction { dir in
            let st = step > 0 ? step : (range.upperBound - range.lowerBound) / 20
            value = max(range.lowerBound, min(range.upperBound, value + (dir == .increment ? st : -st)))
        }
    }
}


/// Spectrum slider: white at the far left, then every hue from red round to red. Drag to pick a colour.
struct ColorSlider: View {
    @Binding var color: Int
    @State private var pos: Double = -1
    private static let whiteZone = 0.08

    static func color(at p: Double) -> Int {
        if p <= whiteZone { return 0xFFFFFF }
        let h = (p - whiteZone) / (1 - whiteZone)
        let u = UIColor(hue: h, saturation: 0.85, brightness: 1, alpha: 1)
        var r: CGFloat = 0, g: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        u.getRed(&r, green: &g, blue: &b, alpha: &a)
        return (Int(r * 255) << 16) | (Int(g * 255) << 8) | Int(b * 255)
    }
    static func pos(of c: Int) -> Double {
        let u = UIColor(red: Double((c >> 16) & 0xFF) / 255, green: Double((c >> 8) & 0xFF) / 255, blue: Double(c & 0xFF) / 255, alpha: 1)
        var h: CGFloat = 0, sat: CGFloat = 0, b: CGFloat = 0, a: CGFloat = 0
        u.getHue(&h, saturation: &sat, brightness: &b, alpha: &a)
        if sat < 0.2 { return whiteZone / 2 }
        return whiteZone + Double(h) * (1 - whiteZone)
    }
    private var stops: [Gradient.Stop] {
        var st: [Gradient.Stop] = [.init(color: .white, location: 0), .init(color: .white, location: Self.whiteZone)]
        for i in 0...12 {
            let h = Double(i) / 12
            st.append(.init(color: Color(hue: h, saturation: 0.85, brightness: 1), location: Self.whiteZone + h * (1 - Self.whiteZone)))
        }
        return st
    }
    private var swatch: Color {
        Color(red: Double((color >> 16) & 0xFF) / 255, green: Double((color >> 8) & 0xFF) / 255, blue: Double(color & 0xFF) / 255)
    }

    var body: some View {
        GeometryReader { g in
            let p = pos < 0 ? Self.pos(of: color) : pos
            let h = g.size.height
            ZStack(alignment: .leading) {
                Capsule().fill(LinearGradient(stops: stops, startPoint: .leading, endPoint: .trailing))
                Text("字幕颜色").font(.subheadline.weight(.medium)).foregroundStyle(.black.opacity(0.75))
                    .padding(.leading, 16).allowsHitTesting(false)
                Circle().fill(swatch)
                    .overlay(Circle().stroke(.white, lineWidth: 3))
                    .shadow(color: .black.opacity(0.35), radius: 3)
                    .frame(width: h - 8, height: h - 8)
                    .offset(x: 4 + CGFloat(p) * (g.size.width - h))
            }
            .contentShape(Capsule())
            .gesture(DragGesture(minimumDistance: 0).onChanged { v in
                let np = max(0, min(1, (v.location.x - h / 2) / max(1, g.size.width - h)))
                pos = np
                let c = Self.color(at: np)
                if c != color { color = c }
            })
        }
        .frame(height: 44)
        .onChange(of: color) { _, c in if pos >= 0 && Self.color(at: pos) != c { pos = -1 } }
        .accessibilityElement()
        .accessibilityLabel("字幕颜色")
        .accessibilityAdjustableAction { dir in
            let np = max(0, min(1, (pos < 0 ? Self.pos(of: color) : pos) + (dir == .increment ? 0.05 : -0.05)))
            pos = np; color = Self.color(at: np)
        }
    }
}

/// 881 fileImporter 取消判定：用户取消静默，真失败才报错
func isSubtitleImportCancel881(_ e: Error) -> Bool {
    if let c = e as? CocoaError, c.code == .userCancelled { return true }
    if let u = e as? URLError, u.code == .cancelled { return true }
    return (e as NSError).code == NSUserCancelledError
}
