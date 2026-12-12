import SwiftUI
import UniformTypeIdentifiers

// MARK: - 1.23.213 电子书阅读页面板：阅读外观（Aa）、听书设置、⋯ 菜单

private func hexColor(_ h: String) -> Color {
    var v: UInt64 = 0
    Scanner(string: String(h.dropFirst())).scanHexInt64(&v)
    return Color(red: Double((v >> 16) & 0xFF) / 255, green: Double((v >> 8) & 0xFF) / 255, blue: Double(v & 0xFF) / 255)
}

// MARK: 1.23.240 电子书阅读页面板统一风格（以「阅读外观」为准，配色跟阅读主题）

extension ReadTheme {
    /// 面板底色
    var panelBG: Color { Color(uiColor: UIColor(hex: ["#F2F2F7", "#EADCC0", "#C6DEC8", "#1C1C1E"][rawValue])) }
    /// 卡片 / 胶囊底色
    var cardBG: Color { Color(uiColor: UIColor(hex: ["#FFFFFF", "#F8F0DF", "#E6F2E6", "#2C2C2E"][rawValue])) }
}

private extension UIColor {
    convenience init(hex h: String) {
        var v: UInt64 = 0
        Scanner(string: String(h.dropFirst())).scanHexInt64(&v)
        self.init(red: CGFloat((v >> 16) & 0xFF) / 255, green: CGFloat((v >> 8) & 0xFF) / 255, blue: CGFloat(v & 0xFF) / 255, alpha: 1)
    }
}

// MARK: 1.23.242 电子书面板一律「纸张主题磨砂」：书页模糊 + 暖白半透明，顶边细高光（不再跟随阅读主题）

enum ReadPaper {
    static let tint = Color(red: 0.94, green: 0.91, blue: 0.84)
    /// 标签 / 未选中按钮
    static let chip = Color.white.opacity(0.55)
    /// 选中
    static let on = Color(red: 0.11, green: 0.11, blue: 0.12)
    /// 当前声音行 / 选中行
    static let current = Color(red: 0.91, green: 0.79, blue: 0.76).opacity(0.75)
    static let red = Color(red: 0.89, green: 0.24, blue: 0.36)
    static var frost: some View {
        ZStack(alignment: .top) {
            Rectangle().fill(.ultraThinMaterial)
            tint.opacity(0.72)
            LinearGradient(colors: [Color.white.opacity(0.85), Color.white.opacity(0)], startPoint: .top, endPoint: .bottom).frame(height: 1.2)
        }
        .environment(\.colorScheme, .light)
    }
}

struct ReadPanelMod: ViewModifier {
    func body(content: Content) -> some View {
        content
            .scrollContentBackground(.hidden)
            .background(ReadPaper.frost.ignoresSafeArea())
            .environment(\.colorScheme, .light)
            .presentationBackground { ReadPaper.frost }
    }
}

struct ReadRowsMod: ViewModifier {
    func body(content: Content) -> some View { content.listRowBackground(ReadPaper.chip) }
}

struct ReadCardMod<S: Shape>: ViewModifier {
    let shape: S
    func body(content: Content) -> some View { content.background(ReadPaper.chip, in: shape) }
}

extension View {
    /// 面板整体：主题底色 + 明暗跟主题
    func readPanel() -> some View { modifier(ReadPanelMod()) }
    /// 列表行：主题卡片色
    func readRows() -> some View { modifier(ReadRowsMod()) }
    /// 卡片底
    func readCard<S: Shape>(in shape: S) -> some View { modifier(ReadCardMod(shape: shape)) }
}

/// 左上粗体标题 + 右边「完成」
struct ReadPanelHeader: View {
    let title: String
    var done: (() -> Void)? = nil
    var body: some View {
        HStack {
            Text(title).font(.title3.bold()).lineLimit(1)
            Spacer()
            if let done { Button("完成", action: done).font(.body.weight(.semibold)).foregroundStyle(Color.accentColor) }
        }
        .padding(.horizontal, 20).padding(.top, 20).padding(.bottom, 6)
    }
}

// MARK: 阅读外观

struct ReadingLookSheet: View {
    let isPDF: Bool
    @AppStorage("reading.fontSize") private var fontSize = 19
    @AppStorage("reading.theme") private var theme = 1
    @AppStorage("reading.scrollMode") private var scrollMode = false
    @AppStorage("reading.font") private var font = 0
    @AppStorage("reading.lineSpacing") private var lineSpacing = 1
    @AppStorage("reading.margin") private var margin = 1
    @State private var importing = false
    @State private var fonts = ReadFonts.list

    private var names: [String] { ReadEbookStyle.fonts.map(\.0) + fonts.map(\.name) }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 18) {
                Text("阅读外观").font(.title3.bold()).padding(.top, 6)
                if !isPDF {
                    block("字号") {
                        HStack(spacing: 12) {
                            Text("A").font(.footnote).foregroundStyle(.secondary)
                            Slider(value: Binding(get: { Double(fontSize) }, set: { fontSize = Int($0.rounded()) }), in: 12...36, step: 1)
                            Text("A").font(.title2)
                            Text("\(fontSize)").font(.footnote.monospacedDigit()).frame(width: 24)
                        }
                        .padding(.horizontal, 14).frame(height: 50)
                        .readCard(in: RoundedRectangle(cornerRadius: 16, style: .continuous))
                    }
                }
                block("主题") {
                    HStack(spacing: 10) {
                        ForEach(ReadTheme.allCases) { th in
                            Button { theme = th.rawValue } label: {
                                VStack(spacing: 6) {
                                    RoundedRectangle(cornerRadius: 12, style: .continuous).fill(th.bg)
                                        .frame(height: 78)
                                        .overlay(alignment: .topLeading) {
                                            VStack(alignment: .leading, spacing: 5) {
                                                Text("山海之间").font(.system(size: 9, weight: .bold)).foregroundStyle(th.fg)
                                                ForEach(0..<4, id: \.self) { i in
                                                    Capsule().fill(th.fg.opacity(0.35)).frame(height: 3).padding(.trailing, i == 3 ? 16 : 0)
                                                }
                                            }
                                            .padding(9)
                                        }
                                        .overlay {
                                            RoundedRectangle(cornerRadius: 12, style: .continuous)
                                                .stroke(theme == th.rawValue ? Color.accentColor : Color.secondary.opacity(0.3), lineWidth: theme == th.rawValue ? 2 : 0.7)
                                        }
                                    Text(th.title).font(.caption.weight(theme == th.rawValue ? .semibold : .regular))
                                        .foregroundStyle(theme == th.rawValue ? Color.primary : Color.secondary)
                                }
                            }
                            .buttonStyle(.plain)
                        }
                    }
                }
                block("翻页方式") {
                    Picker("", selection: $scrollMode) { Text("左右翻页").tag(false); Text("上下滚动").tag(true) }.pickerStyle(.segmented)
                }
                if !isPDF {
                    block("字体") {
                        ScrollView(.horizontal, showsIndicators: false) {
                            HStack(spacing: 8) {
                                ForEach(names.indices, id: \.self) { i in
                                    chip(names[i], on: font == i) { font = i }
                                        .contextMenu {
                                            if i >= ReadEbookStyle.fonts.count {
                                                Button(role: .destructive) { removeFont(i) } label: { Label("删除这个字体", systemImage: "trash") }
                                            }
                                        }
                                }
                                chip("＋导入", on: false) { importing = true }
                            }
                        }
                    }
                    HStack(alignment: .top, spacing: 14) {
                        block("行距") {
                            Picker("", selection: $lineSpacing) { Text("紧凑").tag(0); Text("标准").tag(1); Text("宽松").tag(2) }.pickerStyle(.segmented)
                        }
                        block("边距") {
                            Picker("", selection: $margin) { Text("窄").tag(0); Text("标准").tag(1); Text("宽").tag(2) }.pickerStyle(.segmented)
                        }
                    }
                }
            }
            .padding(20)
        }
        .readPanel()
        .fileImporter(isPresented: $importing, allowedContentTypes: [.font]) { r in
            if case .success(let u) = r, let i = ReadFonts.importFont(u) { fonts = ReadFonts.list; font = i }
        }
    }

    private func removeFont(_ i: Int) {
        let k = i - ReadEbookStyle.fonts.count
        guard fonts.indices.contains(k) else { return }
        ReadFonts.remove(fonts[k])
        fonts = ReadFonts.list
        if font == i { font = 0 } else if font > i { font -= 1 }
    }

    private func block<C: View>(_ t: String, @ViewBuilder _ c: () -> C) -> some View {
        VStack(alignment: .leading, spacing: 8) {
            Text(t).font(.footnote).foregroundStyle(.secondary)
            c()
        }
    }
    private func chip(_ t: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            Text(t).font(.subheadline.weight(on ? .semibold : .regular))
                .padding(.horizontal, 16).frame(height: 36)
                .background { if on { Capsule().fill(Color.accentColor.opacity(0.18)) } else { Color.clear.readCard(in: Capsule()) } }
                .overlay { Capsule().stroke(on ? Color.accentColor : Color.secondary.opacity(0.25), lineWidth: on ? 1.5 : 0.7) }
                .contentShape(Capsule())
        }
        .buttonStyle(.plain)
    }
}

// MARK: 倍速刻度尺

struct ReadSpeedRuler: View {
    @Binding var value: Double
    private let marks: [Double] = [0.5, 0.75, 1.0, 1.25, 1.5, 2.0]
    var body: some View {
        GeometryReader { g in
            let w = g.size.width
            ZStack {
                ForEach(0..<31, id: \.self) { k in
                    Rectangle().fill(Color.secondary.opacity(0.45))
                        .frame(width: 1, height: k % 5 == 0 ? 14 : 8)
                        .position(x: CGFloat(k) / 30 * w, y: k % 5 == 0 ? 37 : 40)
                }
                ForEach(marks, id: \.self) { v in
                    Text(String(format: "%g", v)).font(.caption2.weight(abs(v - value) < 0.01 ? .bold : .regular))
                        .foregroundStyle(abs(v - value) < 0.01 ? Color.primary : Color.secondary)
                        .position(x: CGFloat((v - 0.5) / 1.5) * w, y: 10)
                }
                Capsule().fill(ReadPaper.red).frame(width: 3, height: 24)
                    .position(x: CGFloat((value - 0.5) / 1.5) * w, y: 34)
            }
            .contentShape(Rectangle())
            .gesture(DragGesture(minimumDistance: 0).onChanged { d in
                let v = 0.5 + Double(min(max(0, d.location.x), w) / max(1, w)) * 1.5
                value = min(2, max(0.5, (v / 0.05).rounded() * 0.05))
            })
        }
        .frame(height: 48)
        .padding(.horizontal, 12)
    }
}

// MARK: 听书设置

struct ReadingListenSheet: View {
    @ObservedObject private var tts = ReadingSpeech.shared
    @ObservedObject private var bgm = ReadingBGM.shared
    @ObservedObject private var km = ReadingKokoro.shared
    @AppStorage("reading.ttsEngine") private var engine = 0
    @AppStorage("reading.ttsSpeed") private var speed = 1.0
    @AppStorage("reading.loop") private var loop = 0
    @AppStorage("reading.follow") private var follow = true
    @AppStorage("reading.hlColor") private var hlColor = 0
    @AppStorage("reading.hlMode") private var hlMode = 0
    @AppStorage("reading.edgeVoice") private var edgeVoice = EdgeVoices.all[0].id
    @AppStorage("reading.kokoroVoice") private var kVoice = KokoroVoices.defaultVoice
    @AppStorage("reading.sleepSel") private var sleepSel = 0
    @State private var panel: ListenPanel?
    @Environment(\.dismiss) private var dismiss

    private var sleepSub: String {
        if let e = tts.sleepEnd { return "将在 \(e.formatted(date: .omitted, time: .shortened)) 停止" }
        if tts.sleepChapter { return "本章读完停止" }
        return "设置时间，到时自动暂停"
    }
    private func panelRow(_ t: String, _ sub: String, _ icon: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack(spacing: 12) {
                Image(systemName: icon).foregroundStyle(.secondary).frame(width: 22)
                VStack(alignment: .leading, spacing: 2) {
                    Text(t).font(.body.weight(.medium))
                    Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
                Image(systemName: "chevron.right").font(.footnote.weight(.semibold)).foregroundStyle(.tertiary)
            }
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    private var voiceName: String {
        switch engine {
        case 2: return EdgeVoices.info(edgeVoice).name + " · " + EdgeVoices.info(edgeVoice).desc
        case 1: return km.isReady ? KokoroVoices.title(kVoice) : "Kokoro 人声（未下载）"
        default: return "系统语音 · 中文"
        }
    }
    private var voiceSub: String {
        switch engine {
        case 2: return "Edge 在线人声 · 需联网"
        case 1: return "Kokoro 本地人声 · 离线"
        default: return "iOS 自带 · 离线"
        }
    }

    var body: some View {
        NavigationStack {
          VStack(spacing: 0) {
            ReadPanelHeader(title: "听书设置") { dismiss() }
            List {
                Group {
                    Section {
                        Picker("", selection: $engine) { Text("系统").tag(0); Text("Kokoro").tag(1); Text("Edge").tag(2) }
                            .pickerStyle(.segmented)
                        NavigationLink { ReadingVoiceList() } label: {
                            VStack(alignment: .leading, spacing: 2) {
                                Text(voiceName).font(.body.weight(.medium)).lineLimit(1)
                                Text(voiceSub).font(.caption).foregroundStyle(.secondary)
                            }
                        }
                    } header: { Text("朗读引擎") }

                    Section {
                        ReadSpeedRuler(value: $speed)
                    } header: { Text("倍速  " + String(format: "%gx", speed)) }

                    Section {
                        panelRow("定时关闭", sleepSub, "moon.zzz") { panel = .sleep }
                        panelRow("循环播放", ["不开启", "本句循环", "本章循环"][min(max(loop, 0), 2)], "repeat") { panel = .loop }
                        panelRow("背景音乐", bgm.file.map { bgm.on ? $0 : "已关闭 · \($0)" } ?? "听书时播放背景音乐", "music.note") { panel = .bgm }
                        panelRow("跟读显示", (follow ? "跟随翻页" : "不跟随") + " · " + ["底色", "下划线", "左竖条"][min(max(hlMode, 0), 2)], "text.alignleft") { panel = .follow }
                    }
                }
                .readRows()
            }
            .scrollContentBackground(.hidden).hideTopEdge()
          }
            .readPanel()
            .toolbar(.hidden, for: .navigationBar)
            .sheet(item: $panel) { p in
                ListenPanelSheet(kind: p).presentationDetents([.medium])
            }
            .onAppear { if tts.sleepEnd == nil && !tts.sleepChapter { sleepSel = 0 } }
        }
    }
}

// MARK: 1.23.236 听书设置的分项小面板

enum ListenPanel: String, Identifiable { case sleep, loop, bgm, follow; var id: String { rawValue } }

struct ListenPanelSheet: View {
    let kind: ListenPanel
    @ObservedObject private var tts = ReadingSpeech.shared
    @ObservedObject private var bgm = ReadingBGM.shared
    @AppStorage("reading.loop") private var loop = 0
    @AppStorage("reading.follow") private var follow = true
    @AppStorage("reading.hlColor") private var hlColor = 0
    @AppStorage("reading.hlMode") private var hlMode = 0
    @AppStorage("reading.sleepSel") private var sleepSel = 0
    @State private var pickBGM = false
    @State private var askCustom = false
    @State private var customText = ""

    private var title: String {
        switch kind { case .sleep: return "定时关闭"; case .loop: return "循环播放"; case .bgm: return "背景音乐"; case .follow: return "跟读显示" }
    }

    var body: some View {
        VStack(spacing: 0) {
            ReadSheetTitle(title: title) { trail }
            ScrollView { content.padding(.horizontal, 20).padding(.bottom, 20) }
        }
        .readPanel()
        .fileImporter(isPresented: $pickBGM, allowedContentTypes: [.audio]) { r in
            if case .success(let u) = r { bgm.importFile(u) }
        }
        .alert("自定义定时", isPresented: $askCustom) {
            TextField("分钟", text: $customText).keyboardType(.numberPad)
            Button("取消", role: .cancel) {}
            Button("开始") {
                if let m = Int(customText.trimmingCharacters(in: .whitespaces)), m > 0 { sleepSel = min(m, 1440); tts.setSleep(min(m, 1440)) }
            }
        } message: { Text("多少分钟后停止朗读") }
        .onAppear { if kind == .sleep && tts.sleepEnd == nil && !tts.sleepChapter { sleepSel = 0 } }
    }

    @ViewBuilder private var trail: some View {
        switch kind {
        case .sleep:
            if let e = tts.sleepEnd {
                TimelineView(.periodic(from: .now, by: 1)) { c in
                    let r = max(0, Int(e.timeIntervalSince(c.date)))
                    Text(String(format: "剩 %d:%02d", r / 60, r % 60)).font(.headline.monospacedDigit()).foregroundStyle(ReadPaper.red)
                }
            } else if tts.sleepChapter {
                Text("本章完").font(.headline).foregroundStyle(ReadPaper.red)
            }
        case .bgm:
            if bgm.file != nil { Toggle("", isOn: $bgm.on).labelsHidden() }
        default: EmptyView()
        }
    }

    private func optionRow(_ t: String, on: Bool, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            HStack {
                Text(t).font(.body.weight(.semibold))
                Spacer()
                if on { Image(systemName: "checkmark").font(.body.weight(.semibold)).foregroundStyle(ReadPaper.red) }
            }
            .padding(.horizontal, 22).frame(height: 52)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(on ? ReadPaper.current : ReadPaper.chip))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private var content: some View {
        switch kind {
        case .sleep:
            let presets = [0, -1, 15, 30, 60, 90]
            VStack(spacing: 10) {
                ForEach(presets, id: \.self) { m in
                    optionRow(m == 0 ? "不开启" : (m < 0 ? "读完本章" : "\(m) 分钟"), on: sleepSel == m) { sleepSel = m; tts.setSleep(m) }
                }
                optionRow(sleepSel > 0 && !presets.contains(sleepSel) ? "自定义 · \(sleepSel) 分钟" : "自定义", on: sleepSel > 0 && !presets.contains(sleepSel)) {
                    customText = ""; askCustom = true
                }
            }
        case .loop:
            VStack(spacing: 10) {
                ForEach([(0, "不开启"), (1, "本句循环"), (2, "本章循环")], id: \.0) { item in
                    optionRow(item.1, on: loop == item.0) { loop = item.0 }
                }
            }
        case .bgm:
            VStack(alignment: .leading, spacing: 14) {
                HStack(spacing: 14) {
                    Image(systemName: "music.note").font(.title2).foregroundStyle(.white)
                        .frame(width: 52, height: 52).background(RoundedRectangle(cornerRadius: 12, style: .continuous).fill(Color(red: 0.78, green: 0.70, blue: 0.90)))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(bgm.file ?? "还没有背景音乐").font(.headline).lineLimit(1)
                        Text("循环播放 · 跟朗读同起同停").font(.caption).foregroundStyle(.secondary)
                    }
                    Spacer()
                    Button(bgm.file == nil ? "选择" : "换一首") { pickBGM = true }
                        .font(.subheadline.weight(.semibold)).foregroundStyle(ReadPaper.red).buttonStyle(.plain)
                }
                .padding(14)
                .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(ReadPaper.chip))
                if bgm.file != nil {
                    HStack {
                        Text("音量").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                        Spacer()
                        Text("\(Int((bgm.volume * 100).rounded()))%").font(.headline.monospacedDigit())
                    }
                    .padding(.horizontal, 6).padding(.top, 6)
                    Slider(value: $bgm.volume, in: 0...1).tint(ReadPaper.on).padding(.horizontal, 6)
                    Button { bgm.removeFile() } label: {
                        Text("移除背景音乐").font(.headline).foregroundStyle(ReadPaper.red)
                            .frame(maxWidth: .infinity).frame(height: 54)
                            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(ReadPaper.chip))
                    }
                    .buttonStyle(.plain).padding(.top, 8)
                }
            }
        case .follow:
            VStack(alignment: .leading, spacing: 14) {
                followPreview
                Toggle(isOn: $follow) { Text("播放跟随翻页").font(.headline) }.padding(.horizontal, 6)
                Text("高亮颜色").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 6).padding(.top, 4)
                HStack(spacing: 20) {
                    ForEach(ReadHL.palette.indices, id: \.self) { i in
                        Circle().fill(hexColor(ReadHL.palette[i].0)).frame(width: 40, height: 40)
                            .padding(4)
                            .overlay { if hlColor == i { Circle().stroke(hexColor(ReadHL.palette[i].0), lineWidth: 2.5) } }
                            .onTapGesture { hlColor = i }
                    }
                }
                .padding(.horizontal, 2)
                Text("段落标识").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.horizontal, 6).padding(.top, 4)
                HStack(spacing: 10) {
                    ForEach(Array(["底色", "下划线", "左竖条"].enumerated()), id: \.offset) { i, t in
                        ReadPChip(title: t, on: hlMode == i, height: 50) { hlMode = i }
                    }
                }
            }
        }
    }

    /// 跟读实时预览：中间一句按当前颜色 / 标识样式高亮
    private var followPreview: some View {
        let c = hexColor(ReadHL.palette[max(0, min(hlColor, ReadHL.palette.count - 1))].0)
        return VStack(alignment: .leading, spacing: 10) {
            Text("他把车停进地下二层，")
            Text("熄了火却没有下车。")
                .padding(.horizontal, hlMode == 2 ? 6 : 3).padding(.vertical, 2)
                .background {
                    if hlMode == 0 { RoundedRectangle(cornerRadius: 4).fill(c.opacity(0.22)) }
                }
                .overlay(alignment: .bottom) { if hlMode == 1 { Rectangle().fill(c).frame(height: 2) } }
                .overlay(alignment: .leading) { if hlMode == 2 { Rectangle().fill(c).frame(width: 3) } }
            Text("手机屏幕亮了一下。")
        }
        .font(.system(.body, design: .serif))
        .foregroundStyle(Color(red: 0.2, green: 0.2, blue: 0.2))
        .frame(maxWidth: .infinity, alignment: .leading)
        .padding(18)
        .background(RoundedRectangle(cornerRadius: 20, style: .continuous).fill(Color(red: 0.98, green: 0.96, blue: 0.92)))
    }
}

// MARK: ⋯ 菜单

struct ReadingMoreSheet: View {
    let title: String
    let sub: String
    let marked: Bool
    let act: (String) -> Void
    @Environment(\.dismiss) private var dismiss

    var body: some View {
        VStack(alignment: .leading, spacing: 14) {
            HStack(spacing: 12) {
                RoundedRectangle(cornerRadius: 6, style: .continuous).fill(Color.accentColor.opacity(0.2))
                    .frame(width: 40, height: 54)
                    .overlay { Image(systemName: "book.closed").foregroundStyle(.secondary) }
                VStack(alignment: .leading, spacing: 4) {
                    Text(title).font(.headline).lineLimit(2)
                    Text(sub).font(.caption).foregroundStyle(.secondary).lineLimit(1)
                }
                Spacer()
            }
            .padding(.top, 8)
            VStack(spacing: 0) {
                row("搜索全书", "magnifyingglass", "search")
                Divider().padding(.leading, 52)
                row(marked ? "删除书签" : "添加书签", marked ? "bookmark.fill" : "bookmark", "mark")
                Divider().padding(.leading, 52)
                row("书签与目录", "list.bullet", "toc")
                Divider().padding(.leading, 52)
                row("笔记与划线", "highlighter", "notes")
            }
            .readCard(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            VStack(spacing: 0) {
                row("重命名", "pencil", "rename")
                Divider().padding(.leading, 52)
                row("从阅读库删除", "trash", "delete", red: true)
            }
            .readCard(in: RoundedRectangle(cornerRadius: 18, style: .continuous))
            Spacer(minLength: 0)
        }
        .padding(20)
        .readPanel()
        .presentationDetents([.height(500)])
    }

    private func row(_ t: String, _ icon: String, _ key: String, red: Bool = false) -> some View {
        Button { act(key); dismiss() } label: {
            HStack(spacing: 14) {
                Image(systemName: icon).frame(width: 22)
                Text(t)
                Spacer()
                if !red { Image(systemName: "chevron.right").font(.footnote).foregroundStyle(.tertiary) }
            }
            .padding(.horizontal, 16).frame(height: 50)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        .foregroundStyle(red ? Color.red : Color.primary)
    }
}
