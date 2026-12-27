import SwiftUI

// 方案「静」初版：深色 + 鼠尾草绿。四个页面：声音库 / 正在播放 / 定时（底部弹层）/ 我的混音
// 配色与规范：背景 #0E0F12，卡片 #17181D，主文字 #EDEDED，次要 #8A8D96，强调 #9BC4A8
// 字号：大标题 28/600，标题 17/600，正文 15/400，辅助 13/400；边距 24，圆角 16，网格间距 12

enum JingSage {
    static let bg = Color(jhex: 0x0E0F12)
    static let card = Color(jhex: 0x17181D)
    static let text = Color(jhex: 0xEDEDED)
    static let sub = Color(jhex: 0x8A8D96)
    static let accent = Color(jhex: 0x9BC4A8)
    static let pad: CGFloat = 20   // 1.23.460 收一档
    static let radius: CGFloat = 14
    /// iPad 适配：声音格子按宽度自动排列（iPhone 仍是 3 列）
    static let grid = [GridItem(.adaptive(minimum: 90, maximum: 150), spacing: 10)]
    /// iPad 适配：播放、混音、我的 等内容限宽居中
    static let maxW: CGFloat = 640
}

struct JingMix: Identifiable, Hashable, Codable {
    var id = UUID()
    var name: String
    var levels: [String: Double]   // sound id -> volume
    var sounds: [JingSound] { JingSound.all.filter { levels[$0.id] != nil } }
}

/// 我的混音：存在 UserDefaults，重启后还在
final class JingMixLibrary: ObservableObject {
    private static let key = "jing.mixes"
    @Published var mixes: [JingMix] {
        didSet { if let d = try? JSONEncoder().encode(mixes) { UserDefaults.standard.set(d, forKey: Self.key) } }
    }

    init() {
        if let d = UserDefaults.standard.data(forKey: Self.key),
           let m = try? JSONDecoder().decode([JingMix].self, from: d) {
            mixes = m
        } else {
            mixes = [
                JingMix(name: "雨夜篝火", levels: ["rain": 0.7, "fire": 0.45]),
                JingMix(name: "专注工作", levels: ["cafe": 0.6, "brown-noise": 0.4]),
                JingMix(name: "海边午睡", levels: ["waves": 0.7, "wind": 0.3]),
                JingMix(name: "林间清晨", levels: ["birds": 0.5, "stream": 0.6]),
            ]
        }
    }
}

extension JingMixer {
    /// 载入一个保存的混音：一次换好，已有的声音平滑过渡，不会逐个闪一下
    func load(_ mix: JingMix) {
        setLevels(mix.levels)
        play()
    }
}

// MARK: - 根视图（三个标签页 + 悬浮播放条）

struct SageDesign: View {
    enum Tab: Hashable { case sounds, mixes, me }
    @EnvironmentObject var mixer: JingMixer
    @EnvironmentObject var alarm: JingAlarm
    @State private var wakeCover = false
    @StateObject private var library = JingMixLibrary()
    @Environment(\.dismiss) private var dismiss
    @State private var tab: Tab = .sounds
    @State private var showPlayer = false

    var body: some View {
        // 846 底栏换影视同款真系统 TabView 壳（前四媒体库/直播/来源/设置
        // +搜索圆，与 RootView 一模一样）：原底部只有声音/混音/我三项自绘
        // 胶囊（整条 interactive 玻璃吞点按）。内部三页改顶部胶囊保留，
        // 点四项切根 tab 退出全屏（含媒体库重 tap 回音乐页），搜索回根搜索。
        HarkRootTabShell846(
            bottomBarOnPad928: true,   // 929 iPad 媒体库菜单回底部（同手机/阅读）
            tint: .white,
            onSearch: { HarkRootMenu490.switchTab(4); dismiss() },
            onSelectRoot: { t in HarkRootMenu490.switchTab(t); dismiss() }
        ) {
            VStack(spacing: 0) {
                tabBar
                    .padding(.top, 4)
                ZStack(alignment: .bottom) {
                    Group {
                        switch tab {
                        case .sounds: SageSoundLibrary(onBack: { dismiss() })
                        case .mixes: SageMixes().frame(maxWidth: JingSage.maxW)
                        case .me: SageMe().frame(maxWidth: JingSage.maxW)
                        }
                    }
                    .frame(maxWidth: .infinity, maxHeight: .infinity, alignment: .top)

                    if !mixer.active.isEmpty {
                        JingNowBar { showPlayer = true }
                            .frame(maxWidth: JingSage.maxW)
                            .padding(.horizontal, 16)
                            .padding(.bottom, 10)
                            .transition(.move(edge: .bottom).combined(with: .opacity))
                    }
                }
                .animation(.snappy, value: mixer.active.isEmpty)
            }
        }
        .background {
            ZStack { JingSage.bg; JingScene(strength: 0.55) }.ignoresSafeArea()
        }
        .foregroundStyle(JingSage.text)
        .preferredColorScheme(.dark)
        .environmentObject(library)
        .sheet(isPresented: $showPlayer) {
            SagePlayer().environmentObject(mixer).environmentObject(library).environmentObject(alarm)
                .sheetSize623(.large)
                .presentationDragIndicator(.visible)
                .presentationSizing(.page)
        }
        // 闹钟响了而入睡模式没开着（比如在声音库页）：直接盖一层唤醒页
        .fullScreenCover(isPresented: $wakeCover) {
            JingSleepView().environmentObject(mixer).environmentObject(alarm)
        }
        .onChange(of: alarm.ringing) { _, r in if r && !showPlayer { wakeCover = true } }
    }

    // 846 内部三页胶囊移到顶部（底部让给影视同款四项底栏），声音/混音/我的功能项保留
    private var tabBar: some View {
        HarkBottomMenu490(items: [
            HarkBottomMenuItem490(id: "sounds", title: "声音", icon: "square.grid.2x2", selected: tab == .sounds) { tab = .sounds },
            HarkBottomMenuItem490(id: "mixes", title: "混音", icon: "slider.horizontal.3", selected: tab == .mixes) { tab = .mixes },
            HarkBottomMenuItem490(id: "me", title: "我的", icon: "person", selected: tab == .me) { tab = .me },
        ], dark: true)
        .frame(maxWidth: 520)
    }
}

// MARK: - 页面 1：声音库

struct SageSoundLibrary: View {
    @EnvironmentObject var mixer: JingMixer
    var onBack: () -> Void
    @State private var category: JingCategory? = nil
    @State private var query = ""

    private var greeting: String {
        switch Calendar.current.component(.hour, from: .now) {
        case 5..<11: return "早上好"
        case 11..<14: return "中午好"
        case 14..<18: return "下午好"
        default: return "晚上好"
        }
    }

    private var sounds: [JingSound] {
        var list = JingSound.all
        if let category { list = list.filter { $0.category == category } }
        let q = query.trimmingCharacters(in: .whitespaces)
        if !q.isEmpty { list = list.filter { $0.name.contains(q) || $0.id.contains(q.lowercased()) } }
        return list
    }

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 20) {
                HStack {
                    Button(action: onBack) {
                        Image(systemName: "chevron.left").frame(width: 44, height: 44)
                    }
                    .accessibilityLabel("返回")
                    Spacer()
                }
                .padding(.horizontal, JingSage.pad - 12)

                VStack(alignment: .leading, spacing: 6) {
                    Text(greeting).font(.system(size: 13)).foregroundStyle(JingSage.sub)
                    Text(mixer.isPlaying ? "正在为你播放" : "今晚想听什么")
                        .font(.system(size: 24, weight: .semibold))
                }
                .padding(.horizontal, JingSage.pad)

                // v5：88 个声音，加搜索
                HStack(spacing: 8) {
                    Image(systemName: "magnifyingglass").foregroundStyle(JingSage.sub)
                    TextField("搜索声音，比如 雨、海、键盘", text: $query).tint(.textSelection833)
                        .textInputAutocapitalization(.never).autocorrectionDisabled()
                    if !query.isEmpty {
                        Button { query = "" } label: { Image(systemName: "xmark.circle.fill").foregroundStyle(JingSage.sub) }
                            .hit44(6)
                            .accessibilityLabel("清除搜索")
                    }
                }
                .font(.system(size: 15))
                .padding(.horizontal, 13).frame(height: 40)
                .background(JingSage.card, in: RoundedRectangle(cornerRadius: 12))
                .padding(.horizontal, JingSage.pad)

                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        chip("全部", category == nil) { category = nil }
                        ForEach(JingCategory.allCases) { c in
                            chip(c.rawValue, category == c) { category = c }
                        }
                    }
                    .padding(.horizontal, JingSage.pad)
                }

                LazyVGrid(columns: JingSage.grid, spacing: 10) {
                    ForEach(sounds) { s in JingTile(sound: s) }
                }
                .padding(.horizontal, JingSage.pad)
                .animation(.snappy, value: category)
                if sounds.isEmpty {
                    Text("没有找到「\(query)」").font(.system(size: 15)).foregroundStyle(JingSage.sub)
                        .frame(maxWidth: .infinity).padding(.top, 40)
                }
            }
            .padding(.bottom, 160)
        }
        .scrollDismissesKeyboard(.interactively)   // 801 滚动收键盘
        .tapBlankDismissKeyboard801()   // 801 点空白收键盘
    }

    private func chip(_ t: String, _ on: Bool, _ action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Text(t).font(.system(size: 15))
                .padding(.horizontal, 14).frame(height: 32)
                .background(on ? JingSage.accent : JingSage.card, in: Capsule())
                .foregroundStyle(on ? JingSage.bg : JingSage.text)
        }
        .buttonStyle(.plain)
    }
}

struct JingTile: View {
    @EnvironmentObject var mixer: JingMixer
    @ObservedObject private var dl = JingDownloads.shared
    let sound: JingSound

    var body: some View {
        let on = mixer.isOn(sound)
        VStack(spacing: 10) {
            Image(systemName: sound.symbol)
                .font(.system(size: 21, weight: .light))
                .foregroundStyle(on ? JingSage.accent : JingSage.text)
            Text(sound.name).font(.system(size: 13))
                .foregroundStyle(on ? JingSage.text : JingSage.sub)
            if on {
                JingSlider(value: Binding(get: { mixer.volume(sound) }, set: { mixer.setVolume(sound, $0) }), onEnded: { mixer.persistVolumes() })
                    .padding(.horizontal, 12)
                    .transition(.opacity)
            }
        }
        .frame(maxWidth: .infinity)
        .frame(height: 94)
        .background(JingSage.card, in: RoundedRectangle(cornerRadius: JingSage.radius, style: .continuous))
        .overlay(RoundedRectangle(cornerRadius: JingSage.radius, style: .continuous)
            .stroke(on ? JingSage.accent : Color.clear, lineWidth: 1.5))
        // 1.23.247 按需下载：右上角标出没下载 / 下载中 / 失败
        .overlay(alignment: .topTrailing) {
            Group {
                if dl.isLoading(sound.id) {
                    ProgressView().controlSize(.mini).tint(JingSage.accent)
                } else if dl.failed.contains(sound.id) {
                    Image(systemName: "exclamationmark.circle").foregroundStyle(.orange)
                } else if !JingDownloads.isReady(sound.id) {
                    Image(systemName: "arrow.down.circle").foregroundStyle(JingSage.sub)
                }
            }
            .font(.system(size: 13))
            .padding(8)
        }
        .contentShape(Rectangle())
        .onTapGesture { withAnimation(.snappy) { mixer.toggle(sound) } }
        .sensoryFeedback(.selection, trigger: on)
        .accessibilityElement(children: .combine)
        .accessibilityAddTraits(on ? [.isButton, .isSelected] : .isButton)
    }
}

/// 细音量条（拖动不会触发外层点击）
struct JingSlider: View {
    @Binding var value: Double
    var onEnded: () -> Void = {}
    var body: some View {
        GeometryReader { g in
            ZStack(alignment: .leading) {
                Capsule().fill(Color.white.opacity(0.1))
                Capsule().fill(JingSage.accent).frame(width: g.size.width * value)
            }
            .frame(height: 4)
            .frame(maxHeight: .infinity)
            .contentShape(Rectangle())
            .highPriorityGesture(DragGesture(minimumDistance: 0).onChanged { d in
                value = min(1, max(0, Double(d.location.x / g.size.width)))
            }.onEnded { _ in onEnded() })
        }
        .frame(height: 20)
    }
}

// MARK: - 悬浮播放条

struct JingNowBar: View {
    @EnvironmentObject var mixer: JingMixer
    var open: () -> Void

    var body: some View {
        HStack(spacing: 12) {
            HStack(spacing: -6) {
                ForEach(mixer.active.prefix(3)) { s in
                    Image(systemName: s.symbol).font(.system(size: 13))
                        .frame(width: 27, height: 27)
                        .background(JingSage.bg, in: Circle())
                        .overlay(Circle().stroke(JingSage.card, lineWidth: 2))
                }
            }
            VStack(alignment: .leading, spacing: 2) {
                Text(mixer.title).font(.system(size: 15, weight: .medium)).lineLimit(1)
                Text(mixer.remainingText).font(.system(size: 13).monospacedDigit()).foregroundStyle(JingSage.sub)
            }
            Spacer()
            Button { mixer.togglePlay() } label: {
                Image(systemName: mixer.isPlaying ? "pause.fill" : "play.fill")
                    .font(.system(size: 16))
                    .frame(width: 44, height: 44)
                    .background(JingSage.accent, in: Circle())
                    .foregroundStyle(JingSage.bg)
            }
            .accessibilityLabel(mixer.isPlaying ? "暂停" : "播放")
        }
        .padding(.leading, 14).padding(.trailing, 8).padding(.vertical, 8)
        .background(JingSage.card, in: RoundedRectangle(cornerRadius: 19, style: .continuous))
        .shadow(color: .black.opacity(0.4), radius: 16, y: 6)
        .contentShape(Rectangle())
        .onTapGesture(perform: open)
    }
}

// MARK: - 页面 2：正在播放（混音）

struct SagePlayer: View {
    @EnvironmentObject var mixer: JingMixer
    @EnvironmentObject var library: JingMixLibrary
    @EnvironmentObject var alarm: JingAlarm
    @State private var sleepMode = false
    @Environment(\.dismiss) private var dismiss
    @State private var showTimer = false
    @State private var showAdd = false
    @State private var saved = false
    @State private var dupHint851 = false   // 851 爱心判重提示
    @State private var breathe = false

    var body: some View {
        VStack(spacing: 0) {
            HStack {
                Button { dismiss() } label: { Image(systemName: "chevron.down").frame(width: 44, height: 44) }
                    .accessibilityLabel("收起")
                Spacer()
                Button { sleepMode = true } label: {
                    Label("入睡", systemImage: "moon.zzz").font(.system(size: 15))
                        .padding(.horizontal, 14).frame(height: 36)
                        .background(JingSage.card, in: Capsule())
                        .foregroundStyle(JingSage.accent)
                }
                .disabled(mixer.active.isEmpty)
            }
            .padding(.horizontal, 12)

            ZStack {
                Circle().fill(JingSage.accent.opacity(0.10)).frame(width: 208)
                    .scaleEffect(breathe ? 1.08 : 0.92)
                Circle().fill(JingSage.accent.opacity(0.18)).frame(width: 140)
                    .scaleEffect(breathe ? 0.96 : 1.04)
                Circle().fill(JingSage.accent.opacity(0.35)).frame(width: 70).blur(radius: 10)
            }
            .frame(height: 228)
            .animation(mixer.isPlaying ? .easeInOut(duration: 4).repeatForever(autoreverses: true) : .easeOut(duration: 0.6),
                       value: breathe)
            .onAppear { breathe = mixer.isPlaying }
            .onChange(of: mixer.isPlaying) { _, p in breathe = p }

            VStack(spacing: 6) {
                Text(mixName).font(.system(size: 24, weight: .semibold))
                Text(subtitle)
                    .font(.system(size: 13).monospacedDigit()).foregroundStyle(JingSage.sub)
            }
            .padding(.bottom, 20)

            ScrollView {
                VStack(spacing: 12) {
                    ForEach(mixer.active) { s in layerRow(s) }
                    Button { showAdd = true } label: {
                        HStack {
                            Image(systemName: "plus")
                            Text("添加声音")
                            Spacer()
                        }
                        .font(.system(size: 15))
                        .foregroundStyle(JingSage.accent)
                        .padding(.horizontal, 14).frame(height: 50)
                        .background(JingSage.card, in: RoundedRectangle(cornerRadius: JingSage.radius))
                    }
                    .buttonStyle(.plain)
                }
                .padding(.horizontal, JingSage.pad)
                .animation(.snappy, value: mixer.active.map(\.id))
            }

            HStack {
                Button { showTimer = true } label: {
                    Image(systemName: "timer").font(.system(size: 19))
                        .foregroundStyle(mixer.timerMinutes == nil ? JingSage.sub : JingSage.accent)
                        .frame(width: 50, height: 50)
                }
                .accessibilityLabel("定时关闭")
                Spacer()
                Button { mixer.togglePlay() } label: {
                    Image(systemName: mixer.isPlaying ? "pause.fill" : "play.fill")
                        .font(.system(size: 24))
                        .frame(width: 66, height: 66)
                        .background(JingSage.accent, in: Circle())
                        .foregroundStyle(JingSage.bg)
                }
                .disabled(mixer.active.isEmpty)
                .accessibilityLabel(mixer.isPlaying ? "暂停" : "播放")
                Spacer()
                Button {
                    guard !mixer.active.isEmpty else { return }
                    var levels: [String: Double] = [:]
                    mixer.active.forEach { levels[$0.id] = mixer.volume($0) }
                    // 851 判重：同声音同音量（±1%）已存过就提示，不再重复存一份
                    let dup851 = library.mixes.contains { m in
                        Set(m.levels.keys) == Set(levels.keys) &&
                        levels.allSatisfy { abs((m.levels[$0.key] ?? -1) - $0.value) < 0.01 }
                    }
                    if dup851 { saved = true; dupHint851 = true; return }
                    library.mixes.insert(JingMix(name: mixName, levels: levels), at: 0)
                    saved = true
                } label: {
                    Image(systemName: saved ? "heart.fill" : "heart").font(.system(size: 19))
                        .foregroundStyle(saved ? JingSage.accent : JingSage.sub)
                        .frame(width: 50, height: 50)
                }
                .sensoryFeedback(.success, trigger: saved)
                .accessibilityLabel(saved ? "已存为混音" : "把当前声音存为混音")
            }
            .padding(.horizontal, 32).padding(.vertical, 12)
        }
        .frame(maxWidth: JingSage.maxW)
        .frame(maxWidth: .infinity)
        .foregroundStyle(JingSage.text)
        .background {
            ZStack { JingSage.bg; JingScene() }.ignoresSafeArea()
        }
        .preferredColorScheme(.dark)
        .sheet(isPresented: $showTimer) {
            SageTimerSheet().environmentObject(mixer).environmentObject(alarm)
                .sheetSize623(.fixed)   // 623 固定62%可上拉large
                .presentationBackground(JingSage.card)
                .presentationCornerRadius(28)
        }
        .sheet(isPresented: $showAdd) {
            NavigationStack {
                ScrollView {
                    LazyVGrid(columns: JingSage.grid, spacing: 10) {
                        ForEach(JingSound.all) { s in JingTile(sound: s) }
                    }
                    .padding(JingSage.pad)
                }
                .background(JingSage.bg)
                .navigationTitle("添加声音")
                .navigationBarTitleDisplayMode(.inline)
                .toolbar { Button("完成") { showAdd = false }.tint(JingSage.accent) }
            }
            .environmentObject(mixer)
            .preferredColorScheme(.dark)
            .sheetSize623(.fixed)   // 623 固定62%可上拉large   // 608 无档位网格补三分之一可上拉
        }
        .onChange(of: mixer.active.map(\.id)) { _, _ in saved = false }
        .alert("已在我的混音中", isPresented: $dupHint851) { Button("好", role: .cancel) {} }
            message: { Text("当前声音组合已经存过了，不重复保存。") }
        .fullScreenCover(isPresented: $sleepMode) {
            JingSleepView().environmentObject(mixer).environmentObject(alarm)
        }
        .onChange(of: alarm.ringing) { _, r in if r { sleepMode = true } }
    }

    private var subtitle: String {
        let t = mixer.timerMinutes == nil ? "未定时" : "剩余 " + mixer.remainingText
        return "\(mixer.active.count) 个声音 · " + t
    }

    /// 自动起名：有和保存的混音完全一致的组合就用那个名字
    private var mixName: String {
        let ids = Set(mixer.active.map(\.id))
        if let m = library.mixes.first(where: { Set($0.levels.keys) == ids }) { return m.name }
        switch mixer.active.count {
        case 0: return "还没有声音"
        case 1: return mixer.active[0].name
        default: return mixer.active.prefix(2).map(\.name).joined(separator: "与")
        }
    }

    private func layerRow(_ s: JingSound) -> some View {
        HStack(spacing: 14) {
            Image(systemName: s.symbol).font(.system(size: 18, weight: .light))
                .foregroundStyle(JingSage.accent).frame(width: 24)
            Text(s.name).font(.system(size: 15)).frame(width: 64, alignment: .leading)
            JingSlider(value: Binding(get: { mixer.volume(s) }, set: { mixer.setVolume(s, $0) }), onEnded: { mixer.persistVolumes() })
            Text("\(Int(mixer.volume(s) * 100))%")
                .font(.system(size: 13).monospacedDigit()).foregroundStyle(JingSage.sub).frame(width: 40, alignment: .trailing)
            Button { withAnimation(.snappy) { mixer.toggle(s) } } label: {
                Image(systemName: "xmark").font(.system(size: 13)).foregroundStyle(JingSage.sub)
                    .frame(width: 32, height: 44)
            }
            .buttonStyle(.plain)
            .hit44(6)
            .accessibilityLabel("移除\(s.name)")
        }
        .padding(.horizontal, 14).frame(height: 50)
        .background(JingSage.card.opacity(0.82), in: RoundedRectangle(cornerRadius: JingSage.radius))
    }
}

// MARK: - 页面 3：定时（底部弹层）

struct SageTimerSheet: View {
    @EnvironmentObject var mixer: JingMixer
    @EnvironmentObject var alarm: JingAlarm
    @Environment(\.dismiss) private var dismiss
    @State private var pick: Int? = 30
    @State private var custom = false
    @State private var customMinutes = 90

    private let options: [Int?] = [15, 30, 45, 60, 120, nil]

    var body: some View {
        VStack(alignment: .leading, spacing: 20) {
            VStack(alignment: .leading, spacing: 4) {
                Text("定时关闭").font(.system(size: 17, weight: .semibold))
                Text("时间到后自动停止播放").font(.system(size: 13)).foregroundStyle(JingSage.sub)
            }
            LazyVGrid(columns: Array(repeating: GridItem(.flexible(), spacing: 10), count: 3), spacing: 10) {
                ForEach(options, id: \.self) { m in
                    let on = !custom && pick == m
                    Button { custom = false; pick = m } label: {
                        Text(jingTimerLabel(m)).font(.system(size: 15))
                            .frame(maxWidth: .infinity, minHeight: 44)
                            .background(on ? JingSage.accent : Color.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 12))
                            .foregroundStyle(on ? JingSage.bg : JingSage.text)
                    }
                    .buttonStyle(.plain)
                }
            }
            HStack {
                Toggle(isOn: $custom) { Text("自定义").font(.system(size: 15)) }
                    .tint(JingSage.accent).fixedSize()
                Spacer()
                if custom {
                    Stepper("\(customMinutes) 分钟", value: $customMinutes, in: 5...480, step: 5)
                        .font(.system(size: 15).monospacedDigit()).fixedSize()
                }
            }
            Toggle(isOn: $mixer.fadeOut) { Text("结束前 1 分钟渐弱").font(.system(size: 15)) }
                .tint(JingSage.accent)
            HStack {
                Toggle(isOn: $alarm.enabled) {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("鸟鸣唤醒").font(.system(size: 15))
                        Text("到点鸟鸣 90 秒慢慢变大").font(.system(size: 13)).foregroundStyle(JingSage.sub)
                    }
                }
                .tint(JingSage.accent).fixedSize()
                Spacer()
                if alarm.enabled {
                    DatePicker("", selection: Binding(
                        get: { Calendar.current.date(bySettingHour: alarm.hour, minute: alarm.minute, second: 0, of: .now) ?? .now },
                        set: { d in
                            let c = Calendar.current.dateComponents([.hour, .minute], from: d)
                            alarm.hour = c.hour ?? 7; alarm.minute = c.minute ?? 0
                        }), displayedComponents: .hourAndMinute)
                    .labelsHidden()
                }
            }
            // 851 无声音时不假装开始：禁用并明说先选声音
            if mixer.active.isEmpty {
                Text("还没有选声音，先在声音页选几个再定时。")
                    .font(.system(size: 13)).foregroundStyle(JingSage.sub)
            }
            Button {
                mixer.setTimer(custom ? customMinutes : pick)
                if !mixer.isPlaying { mixer.play() }
                dismiss()
            } label: {
                Text(mixer.active.isEmpty ? "先选声音" : "开始").font(.system(size: 17, weight: .semibold))
                    .frame(maxWidth: .infinity, minHeight: 47)
                    .background(mixer.active.isEmpty ? JingSage.sub.opacity(0.35) : JingSage.accent,
                                in: RoundedRectangle(cornerRadius: JingSage.radius))
                    .foregroundStyle(JingSage.bg)
            }
            .buttonStyle(.plain)
            .disabled(mixer.active.isEmpty)
        }
        .padding(JingSage.pad)
        .foregroundStyle(JingSage.text)
        .preferredColorScheme(.dark)
        .onAppear {
            if let m = mixer.timerMinutes, !options.contains(m) { custom = true; customMinutes = m }
            else { pick = mixer.timerMinutes }
        }
    }
}

// MARK: - 页面 4：我的混音

struct SageMixes: View {
    @EnvironmentObject var mixer: JingMixer
    @EnvironmentObject var library: JingMixLibrary

    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 12) {
                HStack(alignment: .firstTextBaseline) {
                    Text("我的混音").font(.system(size: 24, weight: .semibold))
                    Spacer()
                    Text("\(library.mixes.count) 个组合").font(.system(size: 13)).foregroundStyle(JingSage.sub)
                }
                .padding(.top, 12).padding(.bottom, 8)

                ForEach(library.mixes) { m in mixCard(m) }

                Button {
                    var levels: [String: Double] = [:]
                    mixer.active.forEach { levels[$0.id] = mixer.volume($0) }
                    guard !levels.isEmpty else { return }
                    library.mixes.append(JingMix(name: "新混音 \(library.mixes.count + 1)", levels: levels))
                } label: {
                    HStack { Image(systemName: "plus"); Text(mixer.active.isEmpty ? "先在声音页选几个声音" : "把当前声音存为新混音") }
                        .font(.system(size: 15))
                        .foregroundStyle(mixer.active.isEmpty ? JingSage.sub : JingSage.accent)
                        .frame(maxWidth: .infinity, minHeight: 56)
                        .overlay(RoundedRectangle(cornerRadius: JingSage.radius)
                            .stroke(style: StrokeStyle(lineWidth: 1, dash: [6, 5]))
                            .foregroundStyle(JingSage.sub.opacity(0.5)))
                }
                .buttonStyle(.plain)
            }
            .padding(.horizontal, JingSage.pad)
            .padding(.bottom, 160)
        }
    }

    private func isCurrent(_ m: JingMix) -> Bool {
        mixer.isPlaying && Set(mixer.active.map(\.id)) == Set(m.levels.keys)
    }

    private func mixCard(_ m: JingMix) -> some View {
        let playing = isCurrent(m)
        return HStack(spacing: 14) {
            HStack(spacing: -8) {
                ForEach(m.sounds.prefix(3)) { s in
                    Image(systemName: s.symbol).font(.system(size: 14))
                        .foregroundStyle(JingSage.accent)
                        .frame(width: 32, height: 32)
                        .background(JingSage.bg, in: Circle())
                        .overlay(Circle().stroke(JingSage.card, lineWidth: 2))
                }
            }
            VStack(alignment: .leading, spacing: 4) {
                Text(m.name).font(.system(size: 15, weight: .semibold))
                Text(m.sounds.map(\.name).joined(separator: " · ")).font(.system(size: 13)).foregroundStyle(JingSage.sub)
            }
            Spacer()
            Button { playing ? mixer.pause() : mixer.load(m) } label: {
                Image(systemName: playing ? "pause.fill" : "play.fill").font(.system(size: 14))
                    .frame(width: 44, height: 44)
                    .background(playing ? JingSage.accent : Color.white.opacity(0.08), in: Circle())
                    .foregroundStyle(playing ? JingSage.bg : JingSage.text)
            }
            .buttonStyle(.plain)
            .accessibilityLabel((playing ? "暂停 " : "播放 ") + m.name)
        }
        .padding(13)
        .background(JingSage.card, in: RoundedRectangle(cornerRadius: JingSage.radius))
        .contextMenu {
            Button(role: .destructive) { library.mixes.removeAll { $0.id == m.id } } label: { Label("删除", systemImage: "trash") }
        }
    }
}

// MARK: - 我的

struct SageMe: View {
    @EnvironmentObject var mixer: JingMixer
    @AppStorage("jing.sceneAnim") private var sceneAnim = true
    @State private var showRecords851 = false
    @State private var showAbout851 = false
    var body: some View {
        VStack(alignment: .leading, spacing: 12) {
            Text("我的").font(.system(size: 24, weight: .semibold)).padding(.top, 12)
            Toggle(isOn: $sceneAnim) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("背景动画").font(.system(size: 15))
                    Text("下雨就下雨，篝火就烧火").font(.system(size: 13)).foregroundStyle(JingSage.sub)
                }
            }
            .tint(JingSage.accent)
            .padding(.horizontal, 14).frame(height: 56)
            .background(JingSage.card, in: RoundedRectangle(cornerRadius: JingSage.radius))
            // 851 三行真接：睡眠记录读真实会话记录、后台播放真开关、关于显版本（原纯 Text+假箭头）
            Button { showRecords851 = true } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 2) {
                        Text("睡眠记录").font(.system(size: 15))
                        Text(mixer.sleepRecords851.isEmpty ? "暂无记录" : "\(mixer.sleepRecords851.count) 次")
                            .font(.system(size: 13)).foregroundStyle(JingSage.sub)
                    }
                    Spacer(); Image(systemName: "chevron.right").foregroundStyle(JingSage.sub)
                }
                .padding(.horizontal, 14).frame(height: 56)
                .background(JingSage.card, in: RoundedRectangle(cornerRadius: JingSage.radius))
            }
            .buttonStyle(.plain)
            Toggle(isOn: $mixer.backgroundPlay851) {
                VStack(alignment: .leading, spacing: 2) {
                    Text("后台播放").font(.system(size: 15))
                    Text(mixer.backgroundPlay851 ? "切到后台继续播放" : "切到后台自动暂停")
                        .font(.system(size: 13)).foregroundStyle(JingSage.sub)
                }
            }
            .tint(JingSage.accent)
            .padding(.horizontal, 14).frame(height: 56)
            .background(JingSage.card, in: RoundedRectangle(cornerRadius: JingSage.radius))
            Button { showAbout851 = true } label: {
                HStack { Text("关于 静").font(.system(size: 15)); Spacer()
                    Image(systemName: "chevron.right").foregroundStyle(JingSage.sub) }
                    .padding(.horizontal, 14).frame(height: 50)
                    .background(JingSage.card, in: RoundedRectangle(cornerRadius: JingSage.radius))
            }
            .buttonStyle(.plain)
            Spacer()
        }
        .padding(.horizontal, JingSage.pad)
        .sheet(isPresented: $showRecords851) { recordsSheet851 }
        .sheet(isPresented: $showAbout851) { aboutSheet851 }
    }

    private var recordsSheet851: some View {
        NavigationStack {
            Group {
                if mixer.sleepRecords851.isEmpty {
                    VStack(spacing: 10) {
                        Image(systemName: "moon.zzz").font(.system(size: 34)).foregroundStyle(JingSage.sub)
                        Text("暂无睡眠记录").font(.system(size: 16, weight: .semibold))
                        Text("播放环境音满 1 分钟后，这里会记下每次的时长。")
                            .font(.system(size: 13)).foregroundStyle(JingSage.sub)
                            .multilineTextAlignment(.center)
                    }
                    .padding(24)
                } else {
                    List(mixer.sleepRecords851) { r in
                        VStack(alignment: .leading, spacing: 3) {
                            HStack {
                                Text(r.start, format: .dateTime.month().day().hour().minute())
                                    .font(.system(size: 15, weight: .medium))
                                Spacer()
                                Text(durationText851(r.seconds)).font(.system(size: 14).monospacedDigit())
                                    .foregroundStyle(JingSage.accent)
                            }
                            Text(r.title).font(.system(size: 13)).foregroundStyle(JingSage.sub).lineLimit(1)
                        }
                        .listRowBackground(JingSage.card)
                    }
                    .scrollContentBackground(.hidden)
                }
            }
            .frame(maxWidth: .infinity, maxHeight: .infinity)
            .background(JingSage.bg.ignoresSafeArea())
            .foregroundStyle(JingSage.text)
            .navigationTitle("睡眠记录").navigationBarTitleDisplayMode(.inline)
            .toolbar { Button("完成") { showRecords851 = false } }
        }
        .preferredColorScheme(.dark)
        .sheetSize623(.fixed)
    }

    private func durationText851(_ s: Double) -> String {
        let m = Int(s / 60)
        return m >= 60 ? "\(m / 60) 小时 \(m % 60) 分" : "\(m) 分钟"
    }

    private var aboutSheet851: some View {
        let v = Bundle.main.infoDictionary?["CFBundleShortVersionString"] as? String ?? "—"
        let b = Bundle.main.infoDictionary?["CFBundleVersion"] as? String ?? "—"
        return VStack(spacing: 14) {
            Image(systemName: "leaf").font(.system(size: 40)).foregroundStyle(JingSage.accent)
            Text("静").font(.system(size: 26, weight: .semibold))
            Text("环境音混音 · 睡眠定时 · 鸟鸣唤醒")
                .font(.system(size: 14)).foregroundStyle(JingSage.sub)
            Text("HarkPlayer 版本 \(v)（\(b)）")
                .font(.system(size: 14).monospacedDigit()).foregroundStyle(JingSage.sub)
            Spacer()
        }
        .padding(.top, 36).padding(.horizontal, 24)
        .frame(maxWidth: .infinity, maxHeight: .infinity)
        .background(JingSage.bg.ignoresSafeArea())
        .foregroundStyle(JingSage.text)
        .preferredColorScheme(.dark)
        .sheetSize623(.fixed)
    }
}

#Preview { SageDesign().environmentObject(JingMixer()).environmentObject(JingAlarm()) }

/// 1.23.245 音乐页「环境音」标签打开的独立页面（单独通道）
struct JingAmbientRoot: View {
    @ObservedObject private var mixer = JingMixer.shared
    @ObservedObject private var alarm = JingAlarm.shared
    var body: some View {
        SageDesign()
            .environmentObject(mixer)
            .environmentObject(alarm)
            .onAppear { alarm.attach(to: mixer) }
    }
}
