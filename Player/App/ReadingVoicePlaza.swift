import SwiftUI
import Network

// MARK: - 1.23.242 电子书朗读：声音广场（只属于阅读通道的文字电子书朗读）
// 声音 id：「s」系统语音 / 「k:<sid>」Kokoro / 「e:<Edge id>」。
// 默认声音仍存在 reading.ttsEngine + reading.kokoroVoice / reading.edgeVoice；
// 按书专用声音存 reading.bookVoice.<bookId>，打开该书时生效（ReadVoicePref.bookId）。

enum ReadVoicePref {
    /// 当前打开的书（阅读器打开时设置，关掉时清空）
    static var bookId: String?
    static func key(_ book: String) -> String { "reading.bookVoice." + book }
    /// 本书专用声音
    static var override: String? { bookId.flatMap { UserDefaults.standard.string(forKey: key($0)) } }

    static var defaultId: String {
        let d = UserDefaults.standard
        switch d.integer(forKey: "reading.ttsEngine") {
        case 2: return "e:" + (d.string(forKey: "reading.edgeVoice").flatMap { v in EdgeVoices.all.contains { $0.id == v } ? v : nil } ?? EdgeVoices.all[0].id)
        case 1: return "k:\(d.object(forKey: "reading.kokoroVoice") as? Int ?? KokoroVoices.defaultVoice)"
        default: return "s"
        }
    }
    static var currentId: String { override ?? defaultId }

    static func setDefault(_ vid: String) {
        let d = UserDefaults.standard
        if vid.hasPrefix("e:") { d.set(String(vid.dropFirst(2)), forKey: "reading.edgeVoice"); d.set(2, forKey: "reading.ttsEngine") }
        else if vid.hasPrefix("k:"), let sid = Int(vid.dropFirst(2)) { d.set(sid, forKey: "reading.kokoroVoice"); d.set(1, forKey: "reading.ttsEngine") }
        else { d.set(0, forKey: "reading.ttsEngine") }
    }
    static func setBook(_ book: String, _ vid: String?) {
        UserDefaults.standard.set(vid, forKey: key(book))
    }
    /// 点行选用：本书有专用声音就改专用，否则改默认
    static func choose(_ vid: String) {
        if let b = bookId, override != nil { setBook(b, vid) } else { setDefault(vid) }
        touchRecent(vid)
    }

    static var favorites: [String] {
        get { UserDefaults.standard.stringArray(forKey: "reading.voiceFav") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "reading.voiceFav") }
    }
    static var recent: [String] {
        get { UserDefaults.standard.stringArray(forKey: "reading.voiceRecent") ?? [] }
        set { UserDefaults.standard.set(newValue, forKey: "reading.voiceRecent") }
    }
    static func touchRecent(_ vid: String) {
        var r = recent.filter { $0 != vid }
        r.insert(vid, at: 0)
        recent = Array(r.prefix(20))
    }
}

struct ReadVoice: Identifiable, Hashable {
    let id: String
    let name: String
    let engine: Int        // 0 系统 / 1 Kokoro / 2 Edge
    let accent: String
    let male: Bool
    let tags: [String]
    var initial: String { String(name.prefix(1)) }
    var engineName: String { ["系统", "Kokoro", "Edge"][engine] }
    var meta: String {
        switch engine {
        case 0: return "iOS 自带 · " + accent
        case 1: return "Kokoro · 离线"
        default: return "Edge · " + accent
        }
    }
    var color: Color { ReadVoiceCatalog.color(id) }
}

enum ReadVoiceCatalog {
    private static let edgeMeta: [String: (String, Bool, [String])] = [
        "zh-CN-XiaoxiaoNeural": ("普通话", false, ["温柔", "明亮", "亲切"]),
        "zh-CN-XiaoyiNeural": ("普通话", false, ["活泼", "甜美", "明亮"]),
        "zh-CN-YunxiNeural": ("普通话", true, ["清朗", "少年", "活泼"]),
        "zh-CN-YunjianNeural": ("普通话", true, ["激昂", "沉稳"]),
        "zh-CN-YunxiaNeural": ("普通话", true, ["少年", "活泼"]),
        "zh-CN-YunyangNeural": ("普通话", true, ["沉稳", "播音"]),
        "zh-CN-liaoning-XiaobeiNeural": ("东北", false, ["活泼", "亲切"]),
        "zh-CN-shaanxi-XiaoniNeural": ("陕西", false, ["明亮", "亲切"]),
        "zh-HK-HiuMaanNeural": ("粤语", false, ["温柔", "知性"]),
        "zh-HK-WanLungNeural": ("粤语", true, ["沉稳", "低沉"]),
        "zh-TW-HsiaoChenNeural": ("台湾", false, ["知性", "柔和", "松弛"]),
        "zh-TW-YunJheNeural": ("台湾", true, ["沉稳", "低沉", "磁性"]),
        "en-US-AriaNeural": ("英文", false, ["明亮", "知性"]),
        "en-US-GuyNeural": ("英文", true, ["沉稳"]),
        "ja-JP-NanamiNeural": ("日文", false, ["温柔", "甜美"]),
    ]
    private static let femaleTags = ["温柔", "甜美", "明亮", "清脆", "知性", "柔和"]
    private static let maleTags = ["低沉", "沉稳", "清朗", "少年", "磁性", "松弛"]
    static let styleOrder = ["沉稳", "低沉", "磁性", "温柔", "明亮", "清朗", "活泼", "知性", "甜美", "少年", "松弛", "柔和", "清脆", "亲切", "激昂", "播音", "标准", "清晰"]
    static let accents = ["普通话", "台湾", "粤语", "东北", "陕西", "英文", "日文"]

    static func hash(_ s: String) -> Int { s.unicodeScalars.reduce(5381) { ($0 &* 33 &+ Int($1.value)) & 0x7fffffff } }
    private static let palette: [Color] = [
        Color(red: 0.91, green: 0.60, blue: 0.67), Color(red: 0.47, green: 0.65, blue: 0.90), Color(red: 0.42, green: 0.50, blue: 0.66),
        Color(red: 0.86, green: 0.66, blue: 0.47), Color(red: 0.51, green: 0.67, blue: 0.55), Color(red: 0.93, green: 0.70, blue: 0.55),
        Color(red: 0.46, green: 0.62, blue: 0.78), Color(red: 0.68, green: 0.58, blue: 0.82), Color(red: 0.84, green: 0.55, blue: 0.50),
    ]
    static func color(_ id: String) -> Color { id == "s" ? Color(red: 0.58, green: 0.58, blue: 0.62) : palette[hash(id) % palette.count] }

    static let all: [ReadVoice] = {
        var out: [ReadVoice] = []
        for v in EdgeVoices.all {
            let m = edgeMeta[v.id] ?? ("普通话", v.desc.contains("男"), [])
            out.append(ReadVoice(id: "e:" + v.id, name: String(v.name.split(separator: " ").first ?? Substring(v.name)), engine: 2, accent: m.0, male: m.1, tags: m.2))
        }
        out.append(ReadVoice(id: "s", name: "系统", engine: 0, accent: "普通话", male: false, tags: ["标准", "清晰"]))
        for sid in KokoroVoices.names.indices {
            let n = KokoroVoices.names[sid]
            let num = n.split(separator: "_").last.map(String.init) ?? n
            let male = n.hasPrefix("zm_")
            let zh = n.hasPrefix("z")
            let name = zh ? (male ? "男声 " : "女声 ") + num : num.prefix(1).uppercased() + num.dropFirst()
            // Kokoro 官方没有风格描述：按编号固定分配两个风格标签，方便筛选
            let pool = male ? maleTags : femaleTags
            let h = hash(n)
            let t1 = pool[h % pool.count], t2 = pool[(h / 7 + 1 + h % (pool.count - 1)) % pool.count]
            out.append(ReadVoice(id: "k:\(sid)", name: name, engine: 1, accent: zh ? "普通话" : "英文", male: male, tags: t1 == t2 ? [t1] : [t1, t2]))
        }
        return out
    }()
    static func find(_ id: String) -> ReadVoice? { all.first { $0.id == id } }
    static var current: ReadVoice { find(ReadVoicePref.currentId) ?? all.first { $0.id == "s" }! }
}

@MainActor
final class ReadNetWatch: ObservableObject {
    static let shared = ReadNetWatch()
    @Published private(set) var online = true
    private let monitor = NWPathMonitor()
    private init() {
        monitor.pathUpdateHandler = { p in
            let ok = p.status == .satisfied
            Task { @MainActor in if ReadNetWatch.shared.online != ok { ReadNetWatch.shared.online = ok } }
        }
        monitor.start(queue: DispatchQueue(label: "read.netwatch"))
    }
}

// MARK: 小部件

struct ReadVoiceAvatar: View {
    let v: ReadVoice
    var size: CGFloat = 54
    var dim = false
    var body: some View {
        Text(v.initial).font(.system(size: size * 0.42, weight: .bold)).foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(v.color.opacity(dim ? 0.55 : 1)))
    }
}

struct ReadTag: View {
    let t: String
    var body: some View {
        Text(t).font(.caption.weight(.medium)).foregroundStyle(.secondary)
            .padding(.horizontal, 7).padding(.vertical, 3)
            .background(RoundedRectangle(cornerRadius: 6, style: .continuous).fill(ReadPaper.chip))
    }
}

struct ReadPChip: View {
    let title: String
    let on: Bool
    var height: CGFloat = 40
    var full = true
    let act: () -> Void
    var body: some View {
        Button(action: act) {
            Text(title).font(.subheadline.weight(.semibold)).lineLimit(1).minimumScaleFactor(0.7)
                .foregroundStyle(on ? Color.white : Color.primary)
                .frame(maxWidth: full ? .infinity : nil).padding(.horizontal, full ? 6 : 16).frame(height: height)
                .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(on ? ReadPaper.on : ReadPaper.chip))
        }
        .buttonStyle(.plain)
    }
}

/// 子面板大标题（左粗体，右侧可放状态）
struct ReadSheetTitle<Trail: View>: View {
    let title: String
    @ViewBuilder var trail: () -> Trail
    var body: some View {
        HStack {
            Text(title).font(.title2.bold())
            Spacer()
            trail()
        }
        .padding(.horizontal, 24).padding(.top, 26).padding(.bottom, 12)
    }
}

// MARK: 声音广场

enum ReadVoiceSub: String, Identifiable { case sleep, loop, bgm, follow, speed, filter; var id: String { rawValue } }

struct ReadingVoicePlaza: View {
    let bookId: String
    let sample: String
    let onPlay: () -> Void
    @ObservedObject private var tts = ReadingSpeech.shared
    @ObservedObject private var km = ReadingKokoro.shared
    @ObservedObject private var bgm = ReadingBGM.shared
    @ObservedObject private var net = ReadNetWatch.shared
    @AppStorage("reading.ttsSpeed") private var speed = 1.0
    @AppStorage("reading.loop") private var loop = 0
    @AppStorage("reading.follow") private var follow = true
    @AppStorage("reading.hlMode") private var hlMode = 0
    @State private var tab = 0
    @State private var fEngine: Int?
    @State private var fAccent: String?
    @State private var fMale: Bool?
    @State private var fStyle: String?
    @State private var sub: ReadVoiceSub?
    @State private var detail: ReadVoice?
    @State private var tick = 0

    private var cur: String { _ = tick; return ReadVoicePref.currentId }
    private var favs: Set<String> { _ = tick; return Set(ReadVoicePref.favorites) }

    private var filtered: [ReadVoice] { ReadingVoicePlaza.filter(ReadVoiceCatalog.all, fEngine, fAccent, fMale, fStyle) }
    static func filter(_ a: [ReadVoice], _ e: Int?, _ ac: String?, _ m: Bool?, _ st: String?) -> [ReadVoice] {
        a.filter { v in
            (e == nil || v.engine == e!) && (ac == nil || v.accent == ac!) && (m == nil || v.male == m! && v.engine != 0) && (st == nil || v.tags.contains(st!))
        }
    }
    private var shown: [ReadVoice] {
        _ = tick
        switch tab {
        case 1: let f = ReadVoicePref.favorites; return f.compactMap { ReadVoiceCatalog.find($0) }
        case 2: return ReadVoicePref.recent.compactMap { ReadVoiceCatalog.find($0) }
        case 3: return filtered.filter { $0.engine != 2 }
        default: return filtered
        }
    }

    var body: some View {
        VStack(spacing: 0) {
            tabs.padding(.top, 22)
            if !net.online {
                Text("现在没联网，Edge 声音暂时用不了").font(.subheadline.weight(.semibold))
                    .foregroundStyle(Color(red: 0.75, green: 0.45, blue: 0.12))
                    .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 16).frame(height: 42)
                    .background(RoundedRectangle(cornerRadius: 14, style: .continuous).fill(Color(red: 1, green: 0.93, blue: 0.82).opacity(0.85)))
                    .padding(.horizontal, 18).padding(.top, 12)
            }
            if tab == 0 || tab == 3 { filterBar.padding(.top, 14) }
            ScrollView {
                LazyVStack(spacing: 4) {
                    ForEach(shown) { v in row(v) }
                    if shown.isEmpty {
                        Text(tab == 1 ? "还没有收藏的声音，点心形收藏" : (tab == 2 ? "还没有用过的声音" : "没有符合条件的声音"))
                            .font(.footnote).foregroundStyle(.secondary).padding(.top, 40)
                    }
                }
                .padding(.horizontal, 12).padding(.vertical, 8)
            }
            Divider().opacity(0.5)
            playerBar
        }
        .readPanel()
        .sheet(item: $sub) { s in subSheet(s) }
        .sheet(item: $detail, onDismiss: { ReadingSpeech.shared.stopPreview(); tick += 1 }) { v in
            ReadVoiceDetail(v: v, bookId: bookId, sample: sample) { tick += 1 }
                .presentationDetents([.height(620), .large])
        }
        .onAppear { km.refresh() }
        .onReceive(NotificationCenter.default.publisher(for: UserDefaults.didChangeNotification)) { _ in tick += 1 }
    }

    private var tabs: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 10) {
                ForEach(Array(["声音广场", "收藏", "最近", "离线可用"].enumerated()), id: \.offset) { i, t in
                    ReadPChip(title: t, on: tab == i, height: 40, full: false) { tab = i }
                        .clipShape(Capsule())
                }
            }
            .padding(.horizontal, 20)
        }
    }

    private var filterBar: some View {
        HStack(spacing: 22) {
            fBtn(fEngine.map { ["系统", "Kokoro", "Edge"][$0] } ?? "全部引擎")
            fBtn(fAccent ?? "口音")
            fBtn(fMale.map { $0 ? "男" : "女" } ?? "性别")
            fBtn(fStyle ?? "风格")
            Spacer()
        }
        .padding(.horizontal, 24)
    }
    private func fBtn(_ t: String) -> some View {
        Button { sub = .filter } label: {
            HStack(spacing: 4) {
                Text(t).font(.subheadline.weight(.semibold))
                Image(systemName: "chevron.right").font(.caption2.weight(.semibold)).foregroundStyle(.secondary)
            }
        }
        .buttonStyle(.plain)
    }

    private func row(_ v: ReadVoice) -> some View {
        let off = v.engine == 2 && !net.online
        let isCur = v.id == cur
        return HStack(spacing: 14) {
            ReadVoiceAvatar(v: v, dim: off)
            VStack(alignment: .leading, spacing: 6) {
                HStack(alignment: .firstTextBaseline, spacing: 8) {
                    Text(v.name).font(.headline).foregroundStyle(off ? Color.secondary : Color.primary)
                    Text(v.meta).font(.caption.weight(.medium)).foregroundStyle(.secondary)
                }
                HStack(spacing: 6) { ForEach(v.tags, id: \.self) { ReadTag(t: $0) } }
                    .opacity(off ? 0.6 : 1)
            }
            Spacer(minLength: 4)
            trailing(v, off: off)
        }
        .padding(.horizontal, 10).padding(.vertical, 10)
        .background(RoundedRectangle(cornerRadius: 22, style: .continuous).fill(isCur ? ReadPaper.current : Color.clear))
        .contentShape(Rectangle())
        .onTapGesture {
            guard !off else { return }
            if v.engine == 1 && !km.isReady { startKokoro() }
            ReadVoicePref.choose(v.id)
            tick += 1
        }
        .onLongPressGesture(minimumDuration: 0.4) { detail = v }
    }

    @ViewBuilder private func trailing(_ v: ReadVoice, off: Bool) -> some View {
        if off {
            Text("需联网").font(.footnote).foregroundStyle(.secondary)
        } else if v.engine == 1 && !km.isReady {
            kokoroState
        } else {
            Button {
                var f = ReadVoicePref.favorites
                if let i = f.firstIndex(of: v.id) { f.remove(at: i) } else { f.append(v.id) }
                ReadVoicePref.favorites = f
                tick += 1
            } label: {
                Image(systemName: "heart.fill").font(.title3)
                    .foregroundStyle(favs.contains(v.id) ? ReadPaper.red : Color.secondary.opacity(0.35))
                    .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
        }
    }

    /// Kokoro 是一整个模型一起下载（不是按声音单独下载），所以所有 Kokoro 行显示同一个进度
    @ViewBuilder private var kokoroState: some View {
        switch km.phase {
        case .downloading, .paused, .extracting:
            let p = km.phase == .extracting ? km.extractProgress : Double(km.received) / Double(max(1, km.total))
            Button { if km.phase == .downloading { km.pauseDownload() } else if km.phase == .paused { km.startDownload() } } label: {
                ZStack {
                    Circle().stroke(Color.secondary.opacity(0.2), lineWidth: 4)
                    Circle().trim(from: 0, to: CGFloat(p)).stroke(ReadPaper.red, style: StrokeStyle(lineWidth: 4, lineCap: .round)).rotationEffect(.degrees(-90))
                    if km.phase == .paused { Image(systemName: "play.fill").font(.caption2) }
                    else { Text("\(Int(p * 100))%").font(.system(size: 10, weight: .semibold).monospacedDigit()) }
                }
                .frame(width: 40, height: 40)
            }
            .buttonStyle(.plain)
        default:
            Button { startKokoro() } label: {
                Text(km.phase == .none ? "下载" : "重试").font(.subheadline.weight(.semibold)).foregroundStyle(ReadPaper.red)
                    .padding(.horizontal, 16).frame(height: 34).background(Capsule().fill(ReadPaper.chip))
            }
            .buttonStyle(.plain)
        }
    }
    private func startKokoro() {
        if km.phase == .none || km.phase == .paused { km.startDownload() }
        else if case .failed = km.phase { km.startDownload() }
    }

    // MARK: 底部播放条

    private var sleepStatus: String {
        if let e = tts.sleepEnd { return "剩 \(max(1, Int(ceil(e.timeIntervalSinceNow / 60)))) 分" }
        return tts.sleepChapter ? "本章完" : "关"
    }
    private var playing: Bool { tts.active && !tts.paused }

    private var playerBar: some View {
        VStack(spacing: 14) {
            HStack {
                entry("定时", sleepStatus) { sub = .sleep }
                entry("循环", ["不开启", "本句", "本章"][min(max(loop, 0), 2)]) { sub = .loop }
                entry("背景音乐", bgm.file != nil && bgm.on ? "开" : "关") { sub = .bgm }
                entry("跟读", follow ? ["底色", "下划线", "左竖条"][min(max(hlMode, 0), 2)] : "不跟随") { sub = .follow }
            }
            HStack {
                Button { detail = ReadVoiceCatalog.current } label: { ReadVoiceAvatar(v: ReadVoiceCatalog.current, size: 50) }
                Spacer()
                Button { tts.skipSeconds(-15) } label: { Image(systemName: "gobackward.15").font(.title2).frame(width: 44, height: 44) }
                    .disabled(!tts.active).opacity(tts.active ? 1 : 0.35)
                Spacer()
                Button { onPlay() } label: {
                    ZStack {
                        Circle().fill(ReadPaper.on)
                        if tts.preparing { ProgressView().tint(.white) }
                        else { Image(systemName: playing ? "pause.fill" : "play.fill").font(.title).foregroundStyle(.white) }
                    }
                    .frame(width: 64, height: 64)
                }
                Spacer()
                Button { tts.skipSeconds(15) } label: { Image(systemName: "goforward.15").font(.title2).frame(width: 44, height: 44) }
                    .disabled(!tts.active).opacity(tts.active ? 1 : 0.35)
                Spacer()
                Button { sub = .speed } label: {
                    Text(String(format: "%gx", speed)).font(.subheadline.bold().monospacedDigit())
                        .frame(width: 54, height: 54).background(Circle().fill(ReadPaper.chip))
                }
            }
            .buttonStyle(.plain)
            .foregroundStyle(Color.primary)
        }
        .padding(.horizontal, 22).padding(.top, 14).padding(.bottom, 8)
    }
    private func entry(_ t: String, _ s: String, _ act: @escaping () -> Void) -> some View {
        Button(action: act) {
            VStack(spacing: 3) {
                Text(t).font(.subheadline.weight(.semibold))
                Text(s).font(.caption).foregroundStyle(.secondary).lineLimit(1)
            }
            .frame(maxWidth: .infinity)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }

    @ViewBuilder private func subSheet(_ s: ReadVoiceSub) -> some View {
        switch s {
        case .sleep: ListenPanelSheet(kind: .sleep).presentationDetents([.height(640), .large])
        case .loop: ListenPanelSheet(kind: .loop).presentationDetents([.height(360)])
        case .bgm: ListenPanelSheet(kind: .bgm).presentationDetents([.height(420)])
        case .follow: ListenPanelSheet(kind: .follow).presentationDetents([.height(560)])
        case .speed: ReadSpeedSheet().presentationDetents([.height(360)])
        case .filter:
            ReadVoiceFilter(engine: $fEngine, accent: $fAccent, male: $fMale, style: $fStyle).presentationDetents([.large])
        }
    }
}

// MARK: 倍速

struct ReadSpeedSheet: View {
    @AppStorage("reading.ttsSpeed") private var speed = 1.0
    var body: some View {
        VStack(spacing: 0) {
            ReadSheetTitle(title: "倍速") {
                Text(String(format: "%gx", speed)).font(.title2.bold().monospacedDigit()).foregroundStyle(ReadPaper.red)
            }
            ReadSpeedRuler(value: $speed).padding(.horizontal, 12).padding(.top, 8)
            HStack(spacing: 10) {
                ForEach([0.75, 1.0, 1.25, 1.5, 2.0], id: \.self) { v in
                    ReadPChip(title: String(format: v == 1 || v == 2 ? "%.1fx" : "%gx", v), on: abs(speed - v) < 0.01, height: 48) { speed = v }
                }
            }
            .padding(.horizontal, 20).padding(.top, 26)
            Text("拖动刻度微调，或点常用倍速").font(.footnote).foregroundStyle(.secondary).padding(.top, 22)
            Spacer(minLength: 0)
        }
        .readPanel()
    }
}

// MARK: 筛选

struct ReadVoiceFilter: View {
    @Binding var engine: Int?
    @Binding var accent: String?
    @Binding var male: Bool?
    @Binding var style: String?
    @Environment(\.dismiss) private var dismiss
    private let cols = Array(repeating: GridItem(.flexible(), spacing: 12), count: 3)

    private var count: Int { ReadingVoicePlaza.filter(ReadVoiceCatalog.all, engine, accent, male, style).count }
    private var styles: [String] {
        let used = Set(ReadVoiceCatalog.all.flatMap(\.tags))
        return ReadVoiceCatalog.styleOrder.filter { used.contains($0) }
    }

    var body: some View {
        VStack(spacing: 0) {
            ScrollView {
                VStack(alignment: .leading, spacing: 10) {
                    head("引擎")
                    LazyVGrid(columns: cols, spacing: 12) {
                        ForEach(0..<3, id: \.self) { e in
                            ReadPChip(title: ["系统 · 离线", "Kokoro · 离线", "Edge · 联网"][e], on: engine == e, height: 46) { engine = engine == e ? nil : e }
                        }
                    }
                    head("口音")
                    LazyVGrid(columns: cols, spacing: 12) {
                        ForEach(ReadVoiceCatalog.accents, id: \.self) { a in
                            ReadPChip(title: a, on: accent == a, height: 46) { accent = accent == a ? nil : a }
                        }
                    }
                    head("性别")
                    LazyVGrid(columns: cols, spacing: 12) {
                        ReadPChip(title: "男", on: male == true, height: 46) { male = male == true ? nil : true }
                        ReadPChip(title: "女", on: male == false, height: 46) { male = male == false ? nil : false }
                    }
                    head("风格")
                    LazyVGrid(columns: cols, spacing: 12) {
                        ForEach(styles, id: \.self) { s in
                            ReadPChip(title: s, on: style == s, height: 46) { style = style == s ? nil : s }
                        }
                    }
                }
                .padding(.horizontal, 24).padding(.top, 20).padding(.bottom, 20)
            }
            HStack(spacing: 14) {
                ReadPChip(title: "重置", on: false, height: 54) { engine = nil; accent = nil; male = nil; style = nil }
                ReadPChip(title: "声音数量 · \(count)", on: true, height: 54) { dismiss() }
            }
            .padding(.horizontal, 20).padding(.bottom, 14)
        }
        .readPanel()
    }
    private func head(_ t: String) -> some View {
        Text(t).font(.subheadline.weight(.semibold)).foregroundStyle(.secondary).padding(.top, 14)
    }
}

// MARK: 声音详情（长按）

struct ReadVoiceDetail: View {
    let v: ReadVoice
    let bookId: String
    let sample: String
    let changed: () -> Void
    @ObservedObject private var tts = ReadingSpeech.shared
    @ObservedObject private var km = ReadingKokoro.shared
    @State private var playingIdx: Int?
    @State private var fav = false
    @State private var note: String?
    @Environment(\.dismiss) private var dismiss

    private var en: Bool { v.accent == "英文" }
    private var samples: [(String, String)] {
        let cur = sample.trimmingCharacters(in: .whitespacesAndNewlines)
        return [
            ("用这本书当前这句", cur.isEmpty ? "窗外下着小雨，正适合安静地读一本书。" : cur),
            ("对话片段", en ? "\"You're back?\" she asked softly. \"Yes, it's raining outside.\"" : "「你回来了？」她抬起头，声音很轻。「嗯，外面下雨了。」"),
            ("旁白片段", en ? "The night grew deeper, and one by one the street lamps came on." : "夜色渐深，街灯一盏盏亮起，雨点落在窗上，像有人在轻轻敲门。"),
        ]
    }
    private var metaLine: String {
        var a = [v.engine == 0 ? "iOS 自带" : v.engineName]
        if v.engine != 1 || v.accent != "普通话" { a.append(v.accent) }
        if v.engine != 0 { a.append(v.male ? "男声" : "女声") }
        a.append(v.engine == 2 ? "需联网" : "离线")
        return a.joined(separator: " · ")
    }

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Spacer()
                Button {
                    var f = ReadVoicePref.favorites
                    if let i = f.firstIndex(of: v.id) { f.remove(at: i) } else { f.append(v.id) }
                    ReadVoicePref.favorites = f
                    fav.toggle(); changed()
                } label: {
                    Image(systemName: "heart.fill").font(.title2).foregroundStyle(fav ? ReadPaper.red : Color.secondary.opacity(0.35))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, 24).padding(.top, 20)
            ReadVoiceAvatar(v: v, size: 104)
            Text(v.name).font(.title2.bold()).padding(.top, 14)
            Text(metaLine).font(.subheadline.weight(.medium)).foregroundStyle(.secondary).padding(.top, 4)
            HStack(spacing: 8) { ForEach(v.tags, id: \.self) { ReadTag(t: $0) } }.padding(.top, 12)
            Text("试听").font(.subheadline.weight(.semibold)).foregroundStyle(.secondary)
                .frame(maxWidth: .infinity, alignment: .leading).padding(.horizontal, 28).padding(.top, 22).padding(.bottom, 8)
            VStack(spacing: 8) {
                ForEach(samples.indices, id: \.self) { i in sampleRow(i) }
            }
            .padding(.horizontal, 20)
            if let note { Text(note).font(.caption).foregroundStyle(.secondary).padding(.top, 8) }
            Spacer(minLength: 16)
            HStack(spacing: 14) {
                ReadPChip(title: "只用于本书", on: false, height: 54) {
                    ReadVoicePref.setBook(bookId, v.id); ReadVoicePref.touchRecent(v.id)
                    if v.engine == 1 && !km.isReady && km.phase == .none { km.startDownload() }
                    changed(); dismiss()
                }
                ReadPChip(title: "设为默认声音", on: true, height: 54) {
                    ReadVoicePref.setBook(bookId, nil)
                    ReadVoicePref.setDefault(v.id); ReadVoicePref.touchRecent(v.id)
                    if v.engine == 1 && !km.isReady && km.phase == .none { km.startDownload() }
                    changed(); dismiss()
                }
            }
            .padding(.horizontal, 20).padding(.bottom, 14)
        }
        .readPanel()
        .onAppear { fav = ReadVoicePref.favorites.contains(v.id) }
        .onChange(of: tts.previewing) { _, p in if !p { playingIdx = nil } }
    }

    private func sampleRow(_ i: Int) -> some View {
        let on = playingIdx == i && tts.previewing
        return Button {
            if on { tts.stopPreview(); playingIdx = nil; return }
            if v.engine == 1 && !km.isReady { note = "Kokoro 人声模型还没下载，下载后才能试听"; return }
            note = nil
            playingIdx = i
            tts.previewWith(v.id, text: samples[i].1)
        } label: {
            HStack(spacing: 14) {
                Image(systemName: on ? "pause.fill" : "play.fill").font(.footnote)
                    .foregroundStyle(on ? Color.white : Color.primary)
                    .frame(width: 32, height: 32).background(Circle().fill(on ? ReadPaper.on : Color.white.opacity(0.85)))
                Text(samples[i].0).font(.body.weight(.semibold))
                Spacer()
            }
            .padding(.horizontal, 14).frame(height: 54)
            .background(RoundedRectangle(cornerRadius: 18, style: .continuous).fill(on ? ReadPaper.current : ReadPaper.chip))
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
    }
}
