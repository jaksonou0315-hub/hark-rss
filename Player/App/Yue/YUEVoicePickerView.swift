import SwiftUI
import AVFoundation
import UniformTypeIdentifiers

// 听书「声音广场」（2026-12-13）：从听书页底部「声音」按钮打开的弹层。
// 列表只包含 Narrator / CloudTTS 已支持的音色：系统中文语音（AVSpeechSynthesisVoice）、
// TTSEngine.edge.voices、TTSEngine.kokoro.voices，标识沿用原值，不新增引擎不支持的 voice id。

/// 一个可选音色
struct YUEVoiceOption: Identifiable, Hashable {
    /// 「引擎:音色」，收藏 / 最近按它存
    let id: String
    /// 引擎原生标识：系统为筛选后 AVSpeechSynthesisVoice.identifier，Edge / Kokoro 为 TTSEngine.voices 的 id
    let voiceID: String
    let name: String
    let engine: YUETTSEngine
    let accent: String
    let gender: String          // 女声 / 男声 / 未知
    let tags: [String]
    let avatarHex: UInt32
    let offline: Bool

    var avatarInitial792: String = ""
    var initial: String { avatarInitial792.isEmpty ? String(name.prefix(1)) : avatarInitial792 }
}

/// 听书时阅读页当前句的高亮样式（跟读）
enum YUEFollowStyle: String, CaseIterable, Identifiable {
    case background = "底色", underline = "下划线"
    var id: String { rawValue }
}

/// 音色目录：组装 VoiceOption、查当前音色、切换音色
@MainActor
enum YUEVoiceCatalog {
    static let palette: [UInt32] = [0xB45A5A, 0x437AA6, 0x538055, 0x986D2E, 0xA15AAD,
                                    0x36817A, 0xBF4E74, 0x6772AC, 0x867169, 0x337D9E]   // 810 保色相加深，白字对比≥4.6

    /// 按音色标识固定取色（FNV-1a，不用 hashValue，避免每次启动变色）
    static func color(for key: String) -> UInt32 {
        var h: UInt32 = 2_166_136_261
        for b in key.utf8 { h = (h ^ UInt32(b)) &* 16_777_619 }
        return palette[Int(h % UInt32(palette.count))]
    }

    static func key(_ engine: YUETTSEngine, _ voice: String) -> String { "\(engine.rawValue):\(voice)" }

    /// Edge / Kokoro 音色的口音、性别、风格标签（只描述已有 id）
    private static let meta: [String: (accent: String, gender: String, tags: [String])] = [
        "zh-CN-XiaoxiaoNeural": ("普通话", "女声", ["温暖", "有声书", "新闻"]),
        "zh-CN-XiaoyiNeural": ("普通话", "女声", ["活泼", "卡通"]),
        "zh-CN-YunxiNeural": ("普通话", "男声", ["阳光", "小说"]),
        "zh-CN-YunjianNeural": ("普通话", "男声", ["磁性", "解说"]),
        "zh-CN-YunxiaNeural": ("普通话", "男声", ["少年", "童声"]),
        "zh-CN-YunyangNeural": ("普通话", "男声", ["播音", "新闻"]),
        "zh-CN-liaoning-XiaobeiNeural": ("东北话", "女声", ["方言", "幽默"]),
        "zh-CN-shaanxi-XiaoniNeural": ("陕西话", "女声", ["方言", "爽朗"]),
        "zf_xiaobei": ("普通话", "女声", ["自建", "局域网"]),
        "zf_xiaoni": ("普通话", "女声", ["自建", "局域网"]),
        "zf_xiaoxiao": ("普通话", "女声", ["自建", "温暖"]),
        "zf_xiaoyi": ("普通话", "女声", ["自建", "活泼"]),
        "zm_yunjian": ("普通话", "男声", ["自建", "磁性"]),
        "zm_yunxi": ("普通话", "男声", ["自建", "阳光"]),
        "zm_yunxia": ("普通话", "男声", ["自建", "少年"]),
        "zm_yunyang": ("普通话", "男声", ["自建", "播音"]),
    ]

    static func all(_ narrator: YUENarrator) -> [YUEVoiceOption] {
        system(narrator) + cloud(.edge) + cloud(.kokoro)
    }

    /// 792 只显示筛选后的系统人声（无婷婷/美佳等机械音、无「系统默认」假行），友好名+自然/增强/标准+离线
    static func system(_ narrator: YUENarrator) -> [YUEVoiceOption] {
        narrator.voices.map { v in
            YUEVoiceOption(id: key(.system, v.voice.identifier), voiceID: v.voice.identifier, name: v.displayName,
                           engine: .system, accent: v.accent, gender: v.gender,
                           tags: [v.qualityTag, "离线"], avatarHex: color(for: v.voice.identifier), offline: true,
                           avatarInitial792: String(v.shortName.prefix(1)))
        }
    }

    static func cloud(_ engine: YUETTSEngine) -> [YUEVoiceOption] {
        engine.voices.map { v in
            let parts = v.name.components(separatedBy: " · ")
            let name = parts.first ?? v.name
            let desc = parts.count > 1 ? parts[1] : ""
            let m = meta[v.id]
            let gender = m?.gender ?? (desc.contains("女") ? "女声" : (desc.contains("男") ? "男声" : "未知"))
            return YUEVoiceOption(id: key(engine, v.id), voiceID: v.id, name: name, engine: engine,
                               accent: m?.accent ?? "普通话", gender: gender,
                               tags: m?.tags ?? (desc.isEmpty ? [] : [desc]),
                               avatarHex: color(for: v.id), offline: false)
        }
    }


    static func isSelected(_ o: YUEVoiceOption, _ n: YUENarrator) -> Bool {
        guard o.engine == n.engine else { return false }
        return o.engine == .system ? o.voiceID == n.voiceID : o.voiceID == n.cloudVoice
    }

    /// 当前音色；系统语音标识找不到时回到筛选后最佳自然声（列表首项）
    static func current(_ n: YUENarrator, in list: [YUEVoiceOption]? = nil) -> YUEVoiceOption {
        let options = list ?? all(n)
        return options.first { isSelected($0, n) } ?? options[0]
    }

    /// 切换引擎 + 音色：只改有变化的属性（Narrator 的 didSet 会重启当前句）
    static func select(_ o: YUEVoiceOption, on n: YUENarrator) {
        if n.engine != o.engine { n.engine = o.engine }
        if o.engine == .system {
            if n.voiceID != o.voiceID { n.voiceID = o.voiceID }
        } else if n.cloudVoice != o.voiceID {
            n.cloudVoice = o.voiceID
        }
    }
}

/// 圆形头像：音色名首字 + 按音色固定的底色
struct YUEVoiceAvatar: View {
    let option: YUEVoiceOption
    var size: CGFloat = 48

    var body: some View {
        Text(option.initial)
            .font(.system(size: size * 0.42, weight: .semibold))
            .foregroundStyle(.white)
            .frame(width: size, height: size)
            .background(Circle().fill(Color(hex: option.avatarHex)))   // 810 去0.75浅端渐变，整圆≥4.6
            .overlay(Circle().stroke(.white.opacity(0.55), lineWidth: 1.5))
            .shadow(color: Color(hex: option.avatarHex).opacity(0.35), radius: 6, y: 3)
    }
}

struct YUEVoicePickerView: View {
    @ObservedObject var narrator: YUENarrator
    var accent: Color = .accentColor

    // 937 目录 init 时装好，首帧不再闪「没有符合条件的声音」空态（onAppear 仍刷新迁移）
    init(narrator: YUENarrator, accent: Color = .accentColor) {
        _narrator = ObservedObject(wrappedValue: narrator)   // 961 wrapper backing 直赋
        self.accent = accent
        _catalog = State(initialValue: YUEVoiceCatalog.all(narrator))
    }
    @Environment(\.dismiss) private var dismiss
    @Environment(\.scenePhase) private var scenePhase795   // 795 回前台刷新引导卡/声音集

    @AppStorage("voiceFavorites") private var favoritesRaw = ""     // 逗号分隔 VoiceOption.id
    @AppStorage("voiceRecents") private var recentsRaw = ""         // 逗号分隔，最近的在前，最多 12 个
    @AppStorage("listenFollowStyle") private var followStyle: YUEFollowStyle = .background
    // 661 背景音乐接 ReadingBGM 真实现（导入音频循环混音），删占位菜单
    @ObservedObject private var bgm661 = ReadingBGM.shared
    @State private var showBGMImporter661 = false

    enum PickerTab: String, CaseIterable, Identifiable {
        case square = "声音广场", favorites = "收藏", recent = "最近", offline = "离线可用"
        var id: String { rawValue }
    }

    @State private var tab: PickerTab = .square
    @State private var catalog: [YUEVoiceOption] = []
    @State private var engineFilter: YUETTSEngine?
    @State private var accentFilter: String?
    @State private var genderFilter: String?
    @State private var styleFilter: String?
    @State private var showDownloadGuide792 = false   // 792 本机无普通话自然/增强人声时才出引导卡

    // 1.23.417 奶油暖底照定版图
    private let ink = Color(red: 0.32, green: 0.19, blue: 0.10)
    private let subInk = Color(red: 0.55, green: 0.38, blue: 0.24)
    private let peach = Color(red: 0.65, green: 0.40, blue: 0.29)   // 810 peach加深，白字2.82→4.6

    var body: some View {
        NavigationStack {
            ZStack {
                EbookCreamBackground()
                VStack(spacing: 0) {
                    tabBar
                    filterBar
                    if showDownloadGuide792 && tab == .square { downloadGuide792 }
                    Divider().overlay(ink.opacity(0.12))
                    content
                }
                .frame(maxWidth: Device.isPad ? 640 : .infinity)   // 978 声音页封顶640居中，手机不变
                .frame(maxWidth: .infinity)
            }
            .safeAreaInset(edge: .bottom) {
                VStack(spacing: 0) {
                    bgmStatus881   // 881 背景音乐导入中/成功/失败明说（ReadingBGM.shared）
                    footer
                }
                .frame(maxWidth: Device.isPad ? 640 : .infinity)   // 978 底行与内容同宽640居中
                .frame(maxWidth: .infinity)
            }
            .navigationTitle("声音")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .topBarTrailing) {
                    Button("完成") { dismiss() }
                        .font(.subheadline.weight(.medium)).foregroundStyle(peach)
                        .padding(.horizontal, 13).frame(height: 32)
                        .glass(in: Capsule(), tint: peach.opacity(0.25), interactive: true).hit44(6)   // 663 完成胶囊32扩命中区
                }
            }
        }
        .tint(peach)
        .environment(\.colorScheme, .light)
        .dynamicTypeSize(.large)   // 792 字号锁定不跟系统文字大小变
        .onAppear { refresh795() }
        .onChange(of: scenePhase795) { _, phase in
            if phase == .active { refresh795() }   // 795 去设置下载人声回来，引导卡/列表立刻刷新
        }
        .fileImporter(isPresented: $showBGMImporter661, allowedContentTypes: [.audio]) { r in
            switch r {
            case .success(let u):
                bgm661.importFile(u)   // 881 结果写回 bgm661.importError881/importMessage881，状态行显示
            case .failure(let e):
                // 881 用户取消静默；选择器真失败明说
                if !isReadingImportCancel881(e) {
                    bgm661.importError881 = "导入失败：\(e.localizedDescription)"
                    bgm661.importMessage881 = nil
                }
            }
        }
    }

    /// 795 打开/回前台统一刷新：迁移当前声（不打断正在播的句）、重装目录、刷新下载引导卡、
    /// 收藏/最近里指向已被过滤声音的条目先迁到同名最高档，实在无同名才删除（不再永久误删）
    private func refresh795() {
        narrator.migrateSystemVoice792()
        catalog = YUEVoiceCatalog.all(narrator)
        showDownloadGuide792 = !YUESystemVoices792.hasNaturalMandarin792()
        let valid = Set(catalog.map(\.id))
        let systemPrefix = YUETTSEngine.system.rawValue + ":"
        func fix795(_ raw: String) -> String {
            var out: [String] = []
            for entry in Self.split(raw) {
                var e = entry
                if !valid.contains(e) {
                    guard e.hasPrefix(systemPrefix),
                          let target = YUESystemVoices792.migrationTarget795(
                              oldIdentifier: String(e.dropFirst(systemPrefix.count)),
                              in: narrator.voices)
                    else { continue }
                    e = YUEVoiceCatalog.key(.system, target.voice.identifier)
                }
                if !out.contains(e) { out.append(e) }   // 多个旧档迁到同一新档只留一条
            }
            return out.joined(separator: ",")
        }
        favoritesRaw = fix795(favoritesRaw)
        recentsRaw = fix795(recentsRaw)
    }

    // MARK: 顶部胶囊标签

    private var tabBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                ForEach(PickerTab.allCases) { t in
                    Button {
                        withAnimation(.easeOut(duration: 0.2)) { tab = t }
                    } label: {
                        Text(t.rawValue)
                            .font(.footnote.weight(tab == t ? .semibold : .regular))
                            .padding(.horizontal, 13).frame(height: 34)
                            .foregroundStyle(tab == t ? Color.white : ink)
                            .background {
                                if tab == t {
                                    Capsule().fill(peach)   // 810 去0.85浅端
                                        .shadow(color: peach.opacity(0.4), radius: 6, y: 3)
                                }
                            }
                            .glass(in: Capsule(), tint: tab == t ? peach.opacity(0.35) : .white.opacity(0.35), interactive: true)
                    }
                    .buttonStyle(.plain).hit44(5)   // 663 标签胶囊34扩命中区
                }
            }
            .padding(.horizontal, 16).padding(.vertical, 8)
        }
    }

    // MARK: 792 自然人声下载引导（无可靠深链，只给路径说明，不做假跳转按钮）

    private var downloadGuide792: some View {
        HStack(alignment: .top, spacing: 10) {
            Image(systemName: "arrow.down.circle.fill")
                .font(.system(size: 20)).foregroundStyle(peach)
            VStack(alignment: .leading, spacing: 3) {
                Text("还没下载自然人声").font(.system(size: 14, weight: .semibold)).foregroundStyle(ink)
                Text("去「设置 → 辅助功能 → 朗读内容 → 声音 → 中文（中国大陆）」免费下载悦 / 丽莲 / 翰，下载后回到本页会自动识别，断网也能听。")
                    .font(.system(size: 12)).foregroundStyle(subInk).lineSpacing(2)
                    .fixedSize(horizontal: false, vertical: true)
            }
            Spacer(minLength: 0)
        }
        .padding(12)
        .background(RoundedRectangle(cornerRadius: 16, style: .continuous).fill(Color.white.opacity(0.55)))
        .overlay(RoundedRectangle(cornerRadius: 16, style: .continuous).stroke(peach.opacity(0.35), lineWidth: 1))
        .padding(.horizontal, 16).padding(.bottom, 8)
        .dynamicTypeSize(.large)
    }

    // MARK: 筛选行

    private var filterBar: some View {
        ScrollView(.horizontal, showsIndicators: false) {
            HStack(spacing: 8) {
                filterMenu("全部引擎", engineFilter?.rawValue, YUETTSEngine.allCases.map(\.rawValue)) { v in
                    engineFilter = v.flatMap { YUETTSEngine(rawValue: $0) }
                }
                filterMenu("口音", accentFilter, unique(catalog.map(\.accent))) { accentFilter = $0 }
                filterMenu("性别", genderFilter, ["女声", "男声"]) { genderFilter = $0 }
                filterMenu("风格", styleFilter, unique(catalog.flatMap(\.tags))) { styleFilter = $0 }
            }
            .padding(.horizontal, 16).padding(.bottom, 8)
        }
    }

    private func filterMenu(_ title: String, _ value: String?, _ options: [String],
                            set: @escaping (String?) -> Void) -> some View {
        Menu {
            Button { set(nil) } label: {
                if value == nil { Label("全部", systemImage: "checkmark") } else { Text("全部") }
            }
            ForEach(options, id: \.self) { o in
                Button { set(o) } label: {
                    if value == o { Label(o, systemImage: "checkmark") } else { Text(o) }
                }
            }
        } label: {
            HStack(spacing: 3) {
                Text(value ?? title)
                Image(systemName: "chevron.down").font(.caption2)
            }
            .font(.footnote)
            .padding(.horizontal, 11).frame(height: 30)
            .foregroundStyle(value == nil ? ink : peach)
            .glass(in: Capsule(), tint: value == nil ? .white.opacity(0.35) : peach.opacity(0.3), interactive: true)
        }
        .hit44(7)   // 663 筛选胶囊30扩命中区
    }

    // MARK: 列表

    private var shown: [YUEVoiceOption] {
        let base: [YUEVoiceOption]
        switch tab {
        case .square: base = catalog
        case .favorites:
            let fav = Set(Self.split(favoritesRaw))
            base = catalog.filter { fav.contains($0.id) }
        case .recent:
            base = Self.split(recentsRaw).compactMap { id in catalog.first { $0.id == id } }
        case .offline: base = catalog.filter(\.offline)
        }
        return base.filter { o in
            (engineFilter == nil || o.engine == engineFilter)
                && (accentFilter == nil || o.accent == accentFilter)
                && (genderFilter == nil || o.gender == genderFilter)
                && (styleFilter.map { o.tags.contains($0) } ?? true)
        }
    }

    @ViewBuilder private var content: some View {
        let list = shown
        if list.isEmpty {
            VStack(spacing: 4) {
                ContentUnavailableView(emptyTitle, systemImage: tab == .favorites ? "heart" : "waveform",
                                       description: Text(emptyHint))
                    .foregroundStyle(ink)
                // 937 筛选滤空时给清除入口（原收藏/最近被筛选滤空误报「还没有收藏」且无路可退）
                if hasFilters937 {
                    Button("清除筛选") {
                        engineFilter = nil; accentFilter = nil
                        genderFilter = nil; styleFilter = nil
                    }
                    .font(.system(size: 15, weight: .semibold)).foregroundStyle(.white)
                    .padding(.horizontal, 20).frame(height: 40)
                    .background(peach, in: Capsule()).buttonStyle(.plain).hit44(2)
                }
            }
            .frame(maxHeight: .infinity)
        } else {
            ScrollView {
                LazyVStack(spacing: 0) {
                    ForEach(Array(list.enumerated()), id: \.element.id) { i, o in
                        row(o).padding(.horizontal, 16)
                        if i < list.count - 1 {
                            Divider().overlay(ink.opacity(0.10)).padding(.leading, 80).padding(.trailing, 16)
                        }
                    }
                }
                .padding(.vertical, 6)
            }
        }
    }

    private var hasFilters937: Bool {
        engineFilter != nil || accentFilter != nil || genderFilter != nil || styleFilter != nil
    }
    private var emptyTitle: String {
        if hasFilters937 { return "没有符合条件的声音" }   // 937 筛选滤空不误报还没收藏/没用过
        switch tab {
        case .favorites: return "还没有收藏"
        case .recent: return "还没有用过的声音"
        default: return "没有符合条件的声音"
        }
    }

    private var emptyHint: String {
        if hasFilters937 { return "换个筛选条件，或清除筛选看全部" }
        switch tab {
        case .favorites: return "点声音右侧的心形收藏"
        case .recent: return "在声音广场选一个声音试试"
        default: return "换个筛选条件试试"
        }
    }

    private func row(_ o: YUEVoiceOption) -> some View {
        let selected = YUEVoiceCatalog.isSelected(o, narrator)
        let fav = Self.split(favoritesRaw).contains(o.id)
        return HStack(spacing: 12) {
            Button { choose(o) } label: {
                HStack(spacing: 12) {
                    YUEVoiceAvatar(option: o, size: 52)
                    VStack(alignment: .leading, spacing: 4) {
                        Text(o.name).font(.subheadline.weight(.semibold)).foregroundStyle(ink).lineLimit(1).minimumScaleFactor(0.8)
                        Text("\(o.engine.rawValue) · \(o.accent)").font(.caption).foregroundStyle(subInk)
                        HStack(spacing: 4) {
                            ForEach(Array(o.tags.prefix(3)), id: \.self) { t in
                                Text(t).font(.caption2)
                                    .padding(.horizontal, 8).padding(.vertical, 3)
                                    .foregroundStyle(subInk)
                                    .glass(in: Capsule(), tint: peach.opacity(0.22))
                            }
                        }
                    }
                    Spacer(minLength: 0)
                    if selected {
                        Image(systemName: "checkmark.circle.fill").font(.title3).foregroundStyle(peach)
                    }
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)

            Button { toggleFavorite(o) } label: {
                Image(systemName: fav ? "heart.fill" : "heart")
                    .font(.title3)
                    .foregroundStyle(fav ? peach : subInk.opacity(0.7))
                    .frame(width: 36, height: 36)
                    .contentTransition(.symbolEffect(.replace))
            }
            .buttonStyle(.borderless)
            .accessibilityLabel(fav ? "取消收藏声音" : "收藏声音")
            .hit44(4)
        }
        .padding(.vertical, 8)
        .accessibilityAddTraits(selected ? .isSelected : [])
    }

    // MARK: 底部固定行：定时 / 循环 / 背景音乐 / 跟读

    /// 881 背景音乐导入状态行：导入中转圈、失败红字（带文件名）、成功明说已开启；
    /// 无状态时不占高。数据在 ReadingBGM.shared（bgm661 已 ObservedObject 订阅）
    @ViewBuilder private var bgmStatus881: some View {
        if bgm661.importing881 {
            HStack(spacing: 8) {
                ProgressView().controlSize(.small)
                Text("正在导入背景音乐…").font(.caption).foregroundStyle(subInk)
                Spacer(minLength: 0)
            }
            .padding(.horizontal, 16).padding(.top, 8)
        } else if let e = bgm661.importError881 {
            Text(e).font(.caption).foregroundStyle(.red)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.top, 8)
        } else if let m = bgm661.importMessage881 {
            Text(m).font(.caption).foregroundStyle(subInk)
                .frame(maxWidth: .infinity, alignment: .leading)
                .padding(.horizontal, 16).padding(.top, 8)
        }
    }

    private var footer: some View {
        HStack(spacing: 8) {
            footerMenu("moon.zzz", narrator.sleepRemaining > 0 ? sleepText
                       : (narrator.sleep == .off ? "定时" : narrator.sleep.rawValue)) {
                Picker("定时关闭", selection: $narrator.sleep) {
                    ForEach(YUENarrator.SleepTimer.allCases) { Text($0.rawValue).tag($0) }
                }
            }
            footerMenu("repeat", narrator.loop == .off ? "循环" : "循环·\(narrator.loop.rawValue)") {
                Picker("循环", selection: $narrator.loop) {
                    ForEach(YUENarrator.LoopMode.allCases) { Text($0.rawValue).tag($0) }
                }
            }
            footerMenu("music.note", bgm661.importing881 ? "背景音乐·导入中"
                       : (bgm661.on && bgm661.file != nil ? "背景音乐·开" : "背景音乐·关")) {
                if let f = bgm661.file {
                    Button { bgm661.on.toggle() } label: {
                        Label(bgm661.on ? "关闭背景音乐" : "开启背景音乐", systemImage: bgm661.on ? "checkmark" : "music.note")
                    }
                    Text(f)
                    Button { showBGMImporter661 = true } label: { Label("更换背景音乐文件…", systemImage: "folder") }
                    Button(role: .destructive) { bgm661.removeFile() } label: { Label("移除背景音乐", systemImage: "trash") }
                } else {
                    Button { showBGMImporter661 = true } label: { Label("导入背景音乐文件…", systemImage: "folder") }
                }
            }
            footerMenu(followStyle == .background ? "highlighter" : "underline", "跟读·\(followStyle.rawValue)") {
                Picker("跟读高亮", selection: $followStyle) {
                    ForEach(YUEFollowStyle.allCases) { Text($0.rawValue).tag($0) }
                }
            }
        }
        .padding(.horizontal, 12).padding(.top, 8).padding(.bottom, 6)
    }

    private func footerMenu<C: View>(_ icon: String, _ title: String, @ViewBuilder _ content: () -> C) -> some View {
        Menu { content() } label: {
            VStack(spacing: 4) {
                Image(systemName: icon).font(.system(size: 14))
                Text(title).font(.caption2).lineLimit(1).minimumScaleFactor(0.7)
            }
            .foregroundStyle(ink)
            .frame(maxWidth: .infinity, minHeight: 48)
            .glass(in: RoundedRectangle(cornerRadius: 14, style: .continuous), tint: .white.opacity(0.35), interactive: true)
        }
    }

    private var sleepText: String {
        let r = Int(narrator.sleepRemaining)
        return "\(r / 60):\(String(format: "%02d", r % 60))"
    }

    // MARK: 动作

    private func choose(_ o: YUEVoiceOption) {
        YUEVoiceCatalog.select(o, on: narrator)
        var r = Self.split(recentsRaw).filter { $0 != o.id }
        r.insert(o.id, at: 0)
        recentsRaw = r.prefix(12).joined(separator: ",")
        UIImpactFeedbackGenerator(style: .light).impactOccurred()
        dismiss()
    }

    private func toggleFavorite(_ o: YUEVoiceOption) {
        var f = Self.split(favoritesRaw)
        if let i = f.firstIndex(of: o.id) { f.remove(at: i) } else { f.append(o.id) }
        favoritesRaw = f.joined(separator: ",")
    }

    private func unique(_ items: [String]) -> [String] {
        var seen = Set<String>()
        return items.filter { seen.insert($0).inserted }
    }

    static func split(_ s: String) -> [String] { s.split(separator: ",").map(String.init) }
}
