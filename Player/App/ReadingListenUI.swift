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

struct ReadPanelMod: ViewModifier {
    @AppStorage("reading.theme") private var theme = 1
    func body(content: Content) -> some View {
        let t = ReadTheme(rawValue: theme) ?? .white
        content
            .scrollContentBackground(.hidden)
            .background(t.panelBG.ignoresSafeArea())
            .environment(\.colorScheme, t.dark ? .dark : .light)
            .presentationBackground(t.panelBG)
    }
}

struct ReadRowsMod: ViewModifier {
    @AppStorage("reading.theme") private var theme = 1
    func body(content: Content) -> some View {
        content.listRowBackground((ReadTheme(rawValue: theme) ?? .white).cardBG)
    }
}

struct ReadCardMod<S: Shape>: ViewModifier {
    let shape: S
    @AppStorage("reading.theme") private var theme = 1
    func body(content: Content) -> some View {
        content.background((ReadTheme(rawValue: theme) ?? .white).cardBG, in: shape)
    }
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
                Capsule().fill(Color.accentColor).frame(width: 3, height: 24)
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
    @Environment(\.dismiss) private var dismiss

    private var title: String {
        switch kind { case .sleep: return "定时关闭"; case .loop: return "循环播放"; case .bgm: return "背景音乐"; case .follow: return "跟读显示" }
    }

    var body: some View {
        NavigationStack {
          VStack(spacing: 0) {
            ReadPanelHeader(title: title) { dismiss() }
            List {
                Group { content }.readRows()
            }
            .scrollContentBackground(.hidden).hideTopEdge()
          }
            .readPanel()
            .toolbar(.hidden, for: .navigationBar)
            .fileImporter(isPresented: $pickBGM, allowedContentTypes: [.audio]) { r in
                if case .success(let u) = r { bgm.importFile(u) }
            }
        }
    }

    @ViewBuilder private var content: some View {
        switch kind {
        case .sleep:
            Section {
                HStack(spacing: 8) {
                    ForEach([0, -1, 30, 60, 90], id: \.self) { m in
                        let t = m == 0 ? "关闭" : (m < 0 ? "本章完" : "\(m)分")
                        Button { sleepSel = m; tts.setSleep(m) } label: {
                            Text(t).font(.subheadline.weight(.medium))
                                .foregroundStyle(sleepSel == m ? Color.white : Color.primary)
                                .frame(maxWidth: .infinity).frame(height: 34)
                                .background(Capsule().fill(sleepSel == m ? Color.primary.opacity(0.85) : Color.secondary.opacity(0.12)))
                        }
                        .buttonStyle(.plain)
                    }
                }
                if let e = tts.sleepEnd {
                    Text("将在 \(e.formatted(date: .omitted, time: .shortened)) 停止朗读").font(.footnote).foregroundStyle(.secondary)
                }
            }
        case .loop:
            Section {
                ForEach([(1, "本句循环"), (2, "本章循环"), (0, "不开启")], id: \.0) { item in
                    Button { loop = item.0 } label: {
                        HStack {
                            Text(item.1)
                            Spacer()
                            if loop == item.0 { Image(systemName: "checkmark").foregroundStyle(.tint) }
                        }
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                }
            }
        case .bgm:
            Section {
                if let f = bgm.file {
                    Toggle(isOn: $bgm.on) { Text(f).lineLimit(1) }
                    HStack(spacing: 10) {
                        Image(systemName: "speaker.fill").foregroundStyle(.secondary)
                        Slider(value: $bgm.volume, in: 0...1)
                        Text("\(Int((bgm.volume * 100).rounded()))%").font(.footnote.monospacedDigit()).frame(width: 40, alignment: .trailing)
                    }
                    Button { pickBGM = true } label: { Label("换一首", systemImage: "music.note") }
                    Button(role: .destructive) { bgm.removeFile() } label: { Label("移除背景音乐", systemImage: "trash") }
                } else {
                    Button { pickBGM = true } label: { Label("选择音乐文件", systemImage: "music.note") }
                }
            } footer: { Text("朗读时循环播放，暂停 / 停止朗读时一起停。") }
        case .follow:
            Section {
                Toggle("播放跟随翻页", isOn: $follow)
                HStack {
                    Text("高亮颜色")
                    Spacer()
                    ForEach(ReadHL.palette.indices, id: \.self) { i in
                        Circle().fill(hexColor(ReadHL.palette[i].0)).frame(width: 24, height: 24)
                            .padding(3)
                            .overlay { if hlColor == i { Circle().stroke(hexColor(ReadHL.palette[i].0), lineWidth: 2) } }
                            .onTapGesture { hlColor = i }
                    }
                }
                HStack {
                    Text("段落标识")
                    Spacer()
                    Picker("", selection: $hlMode) { Text("底色").tag(0); Text("下划线").tag(1); Text("左竖条").tag(2) }
                        .pickerStyle(.segmented).frame(maxWidth: 210)
                }
            }
        }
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
