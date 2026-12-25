import SwiftUI
import UIKit

// MARK: - 1.23.255 Phase 3 feature workspaces（弹幕搜索中心 / 字幕搜索中心 / AI 观影助手）
// 1.23.261 三个工作区改为底部升起抽屉（固定高度见 CPLayout），标题行固定、内容滚动。字幕搜索接 Hark 在线字幕（射手网 / OpenSubtitles），弹幕接 Hark DanmakuStore；
// 851 AI 观影助手真接 AITranslateConfig 通用 chat；弹幕搜索删无源的社区/外部假筛选，热度按同窗弹幕密度真排序，屏蔽词持久化并滤渲染层。

/// Phase3 filterMenu 的胶囊样式（Hark 加的「字幕设置」「导入」等入口也用它）
@MainActor
func cpFilterChipLabel(_ text: String, icon: String = "chevron.down") -> some View {
    HStack(spacing: 5) {
        Text(text)
        Image(systemName: icon).font(.system(size: 8, weight: .bold))
    }
    .font(.system(size: 12, weight: .medium))
    .padding(.horizontal, 12)
    .frame(height: 32)
    .background(.white.opacity(0.07), in: Capsule())
}

// MARK: - 弹幕搜索中心

struct CPDanmakuHit: Identifiable {
    let id: Int
    let text: String
    let source: String
    let time: Double
    /// 851 热度：该条前后 5 秒窗内的弹幕条数（真实密度，非后端热度）
    var heat851 = 0
}

struct CPDanmakuSearchCenter: View {
    @ObservedObject var vm: CPPlayerViewModel
    @ObservedObject var store: DanmakuStore
    let onClose: () -> Void
    /// 820 搜索词上提播放页：旋转容器重建（竖 sheet ↔ 横浮动）不丢，onAppear 按词重算结果
    @Binding var query: String
    @State private var sort = "时间顺序"
    // 851 屏蔽词持久化（DanmakuPrefs.blockedWords851），搜索与渲染层共用同一份
    @State private var blockedWords = DanmakuPrefs.blockedWords851
    @State private var newBlockedWord = ""
    @State private var filtered: [CPDanmakuHit] = []
    @State private var total = 0

    private let limit = 300

    var body: some View {
        CPPanelPage(title: "弹幕搜索中心", subtitle: "搜索、定位和管理当前影片的弹幕", onClose: onClose) {
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.48))
                TextField("搜索弹幕内容、关键词……", text: $query).tint(.textSelection833)
                    .tapBlankDismissKeyboard801()   // 801 点空白收键盘
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.4))
                    }
                    .accessibilityLabel("清除搜索")
                    .hit44(10)
                }
            }
            .font(.system(size: 15))
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))

            ScrollView(.horizontal, showsIndicators: false) {
                HStack(spacing: 8) {
                    // 851 已删「全部来源/社区弹幕/外部弹幕」假筛选：弹幕只有一个已加载来源，
                    // 来源切换走下面真实的弹幕源菜单（dandanplay 兼容服务器）与显示设置
                    Menu {
                        ForEach(store.candidates) { cand in
                            Button {
                                vm.danmakuEnabled = true
                                Task { await store.choose(cand) }
                            } label: {
                                if store.current?.id == cand.id { Label(cand.title + " — " + cand.server, systemImage: "checkmark") }
                                else { Text(cand.title + " — " + cand.server) }
                            }
                        }
                        Button { vm.showDanmakuSearch = true } label: { Label("搜索弹幕源…", systemImage: "magnifyingglass") }
                    } label: {
                        Label(store.current?.server ?? "弹幕源", systemImage: "server.rack")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.7))
                            .padding(.horizontal, 12).frame(height: 32)
                            .background(.white.opacity(0.07), in: Capsule())
                    }
                    Button { vm.togglePanel(.danmakuSettings) } label: {
                        Label("显示设置", systemImage: "slider.horizontal.3")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.7))
                            .padding(.horizontal, 12).frame(height: 32)
                            .background(.white.opacity(0.07), in: Capsule())
                    }
                    .buttonStyle(.plain)
                    Menu {
                        Button("时间顺序") { sort = "时间顺序" }
                        // 851 热度优先真排序：按该条前后 5 秒窗内弹幕密度降序
                        Button("热度优先") { sort = "热度优先" }
                    } label: {
                        Label(sort, systemImage: "arrow.up.arrow.down")
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(.white.opacity(0.7))
                            .padding(.horizontal, 12).frame(height: 32)
                            .background(.white.opacity(0.07), in: Capsule())
                    }
                }
            }

            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("搜索结果").font(.system(size: 15, weight: .semibold))
                    Text("\(countText)条匹配弹幕 · 当前 \(vm.currentTimeText)")
                        .font(.system(size: CPLayout.subtitleSize)).foregroundStyle(.white.opacity(0.45))
                }
                Spacer()
                Text(vm.danmakuMode)
                    .font(.system(size: 12, weight: .medium))
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.white.opacity(0.08), in: Capsule())
            }

            LazyVStack(spacing: 0) {
                if filtered.isEmpty {
                    Text(emptyText)
                        .font(.system(size: CPLayout.subtitleSize)).foregroundStyle(.white.opacity(0.45))
                        .frame(maxWidth: .infinity).padding(.vertical, 16)
                }
                ForEach(filtered) { item in
                    Button {
                        vm.seek(to: item.time)
                        vm.closePanel()
                    } label: {
                        HStack(spacing: 12) {
                            VStack(spacing: 3) {
                                Text(timeLabel(item.time))
                                    .font(.system(size: 12, weight: .semibold, design: .rounded).monospacedDigit())
                                Text("定位")
                                    .font(.system(size: 10)).foregroundStyle(.white.opacity(0.4))
                            }
                            .frame(width: 56)
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.text).font(.system(size: 15, weight: .medium)).foregroundStyle(.white).lineLimit(1)
                                Text(sort == "热度优先" ? "热度 \(item.heat851) 条/10秒 · \(item.source)" : item.source)
                                    .font(.system(size: CPLayout.subtitleSize)).foregroundStyle(.white.opacity(0.42)).lineLimit(1)
                            }
                            Spacer()
                            Image(systemName: "arrow.up.right")
                                .font(.system(size: 11, weight: .semibold))
                                .foregroundStyle(.white.opacity(0.42))
                        }
                        .frame(height: CPLayout.rowHeight)
                        .contentShape(Rectangle())
                    }
                    .buttonStyle(.plain)
                    Divider().overlay(.white.opacity(0.07))
                }
            }

            Divider().overlay(.white.opacity(0.1))
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 3) {
                    Text("屏蔽词管理").font(.system(size: 15, weight: .semibold))
                    Text("命中屏蔽词的弹幕不在画面和搜索结果中显示")
                        .font(.system(size: CPLayout.subtitleSize)).foregroundStyle(.white.opacity(0.42)).lineLimit(1)
                }
                Spacer()
                HStack(spacing: 6) {
                    TextField("添加词语", text: $newBlockedWord).tint(.textSelection833)
                        .font(.system(size: 12)).frame(width: 92)
                    Button {
                        let word = newBlockedWord.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !word.isEmpty && !blockedWords.contains(word) {
                            blockedWords.append(word)
                            DanmakuPrefs.blockedWords851 = blockedWords   // 851 持久化+滤渲染层
                        }
                        newBlockedWord = ""
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .bold))
                            .frame(width: 28, height: 28)
                            .background(.white, in: Circle()).foregroundStyle(.black)
                    }
                    .accessibilityLabel("添加屏蔽词")
                    .hit44(6)
                }
                .padding(6).background(.white.opacity(0.07), in: Capsule())
            }
            HStack(spacing: 7) {
                ForEach(blockedWords, id: \.self) { word in
                    HStack(spacing: 5) {
                        Text(word)
                        Button {
                            blockedWords.removeAll { $0 == word }
                            DanmakuPrefs.blockedWords851 = blockedWords   // 851 持久化+滤渲染层
                        } label: {
                            Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                        }
                        .accessibilityLabel("删除屏蔽词\(word)")
                        .hit44(3)
                    }
                    .font(.system(size: 12))
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.white.opacity(0.08), in: Capsule())
                }
                Spacer()
                Text("不支持发送弹幕").font(.system(size: 11)).foregroundStyle(.white.opacity(0.35))
            }
        }
        .onAppear(perform: recompute)
        .onChange(of: query) { _, _ in recompute() }
        .onChange(of: sort) { _, _ in recompute() }
        .onChange(of: blockedWords) { _, _ in recompute() }
        .onChange(of: store.comments.count) { _, _ in recompute() }
    }

    private var countText: String {
        total > filtered.count ? "\(filtered.count)+ " : "\(filtered.count) "
    }

    private var emptyText: String {
        if !vm.danmakuEnabled { return "弹幕已关闭，可在「显示设置」中开启。" }
        if store.searching { return "正在匹配弹幕…" }
        if store.comments.isEmpty { return store.status.isEmpty ? "当前没有已加载的弹幕" : store.status }
        return "没有匹配的弹幕"
    }

    /// 只在搜索条件 / 弹幕列表变化时过滤（不在 body 里扫几千条弹幕）
    private func recompute() {
        let q = query.trimmingCharacters(in: .whitespaces)
        let words = blockedWords
        let name = store.current?.server ?? "已加载弹幕"
        // 851 热度：全部弹幕时间轴排序后二分算每条 ±5 秒窗内条数（密度即热度）
        let times = store.comments.map(\.t).sorted()
        func heat851(_ t: Double) -> Int {
            func bound(_ v: Double) -> Int {
                var lo = 0, hi = times.count
                while lo < hi { let m = (lo + hi) / 2; if times[m] < v { lo = m + 1 } else { hi = m } }
                return lo
            }
            return bound(t + 5) - bound(t - 5)
        }
        var out: [CPDanmakuHit] = []
        var count = 0
        for (i, c) in store.comments.enumerated() {
            guard q.isEmpty || c.text.localizedCaseInsensitiveContains(q) else { continue }
            guard !words.contains(where: { c.text.localizedCaseInsensitiveContains($0) }) else { continue }
            count += 1
            out.append(CPDanmakuHit(id: i, text: c.text, source: name, time: c.t, heat851: heat851(c.t)))
        }
        if sort == "热度优先" {
            out.sort { $0.heat851 != $1.heat851 ? $0.heat851 > $1.heat851 : $0.time < $1.time }
        } else {
            out.sort { $0.time < $1.time }
        }
        filtered = Array(out.prefix(limit))
        total = count
    }

    private func timeLabel(_ seconds: Double) -> String {
        String(format: "%02d:%02d", Int(seconds) / 60, Int(seconds) % 60)
    }
}

// MARK: - 字幕搜索中心

struct CPSubtitleSearchCenter: View {
    @ObservedObject var vm: CPPlayerViewModel
    let onClose: () -> Void
    /// 字幕面板里「搜索」带过来的关键词
    static var pendingQuery: String?
    /// 820 搜索词上提播放页：旋转不丢；重建后结果为空时按保留词自动重搜（见 onAppear）
    @Binding var query: String
    @State private var language = "全部语言"
    @State private var kind = "全部类型"
    @State private var selectedResult: String?
    @State private var results: [OnlineSubtitle] = []
    @State private var loading = false
    @State private var searched = false

    private var languages: [String] {
        var seen = Set<String>()
        return ["全部语言"] + results.map(\.language).filter { !$0.isEmpty && seen.insert($0).inserted }
    }

    private var filtered: [OnlineSubtitle] {
        results.filter {
            (language == "全部语言" || $0.language == language) &&
            (kind == "全部类型" || Self.format($0).localizedCaseInsensitiveContains(kind))
        }
    }

    private var selected: OnlineSubtitle? { results.first { $0.id == selectedResult } }

    static func format(_ s: OnlineSubtitle) -> String {
        let t = s.title.lowercased()
        if t.contains(".ass") || t.contains(".ssa") { return "ASS" }
        if t.contains(".vtt") { return "WebVTT" }
        if t.contains(".srt") { return "SRT" }
        if t.contains(".zip") || t.contains(".rar") || t.contains(".7z") { return "压缩包" }
        return "外挂字幕"
    }

    var body: some View {
        CPPanelPage(title: "字幕搜索中心", subtitle: "查找外挂字幕、管理本地字幕和翻译方式", onClose: onClose, spacing: 12, trailing: {
            Button {
                if let s = selected, let c = vm.controller {
                    Task { await c.loadOnline(s) }
                    onClose()
                }
            } label: {
                Text("添加字幕")
                    .font(.system(size: CPLayout.subtitleSize, weight: .semibold))
                    .foregroundStyle(.black)
                    .padding(.horizontal, 14)
                    .frame(height: 28)
                    .background(.white, in: Capsule())
            }
            .buttonStyle(.plain)
            .disabled(selected == nil)
            .opacity(selected == nil ? 0.4 : 1)
        }, content: {
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.45))
                TextField("搜索影片名、字幕语言或关键词", text: $query).tint(.textSelection833)
                    .tapBlankDismissKeyboard801()   // 801 点空白收键盘
                    .font(.system(size: 15))
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .onSubmit { run() }
                if loading { ProgressView().tint(.white).scaleEffect(0.8) }
            }
            .padding(.horizontal, 14)
            .frame(height: 44)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))

            HStack(spacing: 10) {
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 8) {
                        filterMenu("语言", value: $language, options: languages)
                        filterMenu("格式", value: $kind, options: ["全部类型", "SRT", "ASS", "WebVTT"])
                        // Hark：字幕轨道 / AI 字幕 / 翻译 / 样式，以及导入
                        Button { vm.togglePanel(.subtitleSettings) } label: { cpFilterChipLabel("字幕轨道与翻译", icon: "chevron.right") }
                            .buttonStyle(.plain)
                        if let c = vm.controller {
                            Menu {
                                Button { SubFilePicker.present { u in c.loadLocalSub(u) } } label: {
                                    Label(c.request.source.kind == .local ? "导入字幕" : "从本机文件导入", systemImage: "folder")
                                }
                                if c.request.source.kind != .local, !c.request.source.kind.isMediaServer {
                                    Button { CloudSubPicker.present(c) } label: { Label("从网盘导入", systemImage: "externaldrive.badge.icloud") }
                                }
                            } label: { cpFilterChipLabel("导入本地字幕") }
                        }
                    }
                }
                Text("\(filtered.count) 个结果").font(.system(size: 12)).foregroundStyle(.white.opacity(0.45))
            }

            HStack {
                Text(selected.map { "已选择：\($0.title)" } ?? "推荐字幕")
                    .font(.system(size: 15, weight: .semibold))
                    .lineLimit(1)
                Spacer()
                Text("射手网 / OpenSubtitles · 添加后自动转 UTF-8 并切换").font(.system(size: 11)).foregroundStyle(.white.opacity(0.4)).lineLimit(1)
            }

            LazyVStack(spacing: 8) {
                if let note = emptyNote {
                    Text(note)
                        .font(.system(size: CPLayout.subtitleSize)).foregroundStyle(.white.opacity(0.5))
                        .multilineTextAlignment(.center)
                        .frame(maxWidth: .infinity).padding(.vertical, 16)
                }
                ForEach(filtered) { item in
                    Button { selectedResult = item.id } label: {
                        HStack(spacing: 12) {
                            RoundedRectangle(cornerRadius: 8)
                                .fill(.white.opacity(0.07))
                                .frame(width: 36, height: 36)
                                .overlay(Image(systemName: "captions.bubble").font(.system(size: 15)))
                            VStack(alignment: .leading, spacing: 2) {
                                Text(item.title).font(.system(size: 15, weight: .semibold)).lineLimit(1)
                                Text("\(Self.format(item)) · \(item.provider)").font(.system(size: CPLayout.subtitleSize)).foregroundStyle(.white.opacity(0.45)).lineLimit(1)
                            }
                            Spacer()
                            Text(item.language).font(.system(size: 12, weight: .medium)).foregroundStyle(.white.opacity(0.62))
                            Image(systemName: selectedResult == item.id ? "checkmark.circle.fill" : "chevron.right")
                                .font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
                        }
                        .padding(.horizontal, 12)
                        .frame(height: CPLayout.rowHeight)
                        .background(selectedResult == item.id ? Color.white.opacity(0.12) : Color.white.opacity(0.045),
                                    in: RoundedRectangle(cornerRadius: 12))
                    }
                    .buttonStyle(.plain)
                }
            }
        }, footer: { EmptyView() })
        .onAppear {
            if let q = Self.pendingQuery, !q.isEmpty {
                Self.pendingQuery = nil
                query = q
                run()
            } else if query.isEmpty, let c = vm.controller {
                query = c.searchQuery
                if SubtitleService.hasOnlineProvider { run() }
            } else if !query.isEmpty, results.isEmpty, !searched {
                // 820 旋转重建：词保留、结果已丢，按原词重搜恢复（不改搜索口径）
                if SubtitleService.hasOnlineProvider { run() }
            }
        }
    }

    private var emptyNote: String? {
        if vm.controller == nil { return "当前播放内核未接入在线字幕。" }
        if !SubtitleService.hasOnlineProvider { return "请先在「设置 › 字幕」里填写射手网(assrt) Token 或 OpenSubtitles API Key。" }
        if loading && results.isEmpty { return "正在搜索字幕…" }
        if searched && results.isEmpty { return "没有找到字幕，换个关键词试试。" }
        if !results.isEmpty && filtered.isEmpty { return "没有符合筛选条件的字幕。" }
        return nil
    }

    private func run() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, vm.controller != nil, !loading else { return }
        loading = true
        selectedResult = nil
        Task {
            let r = await SubtitleService.search(q)
            results = r
            language = "全部语言"
            loading = false
            searched = true
        }
    }

    private func filterMenu(_ title: String, value: Binding<String>, options: [String]) -> some View {
        Menu {
            ForEach(options, id: \.self) { option in
                Button(option) { value.wrappedValue = option }
            }
        } label: {
            cpFilterChipLabel("\(title)：\(value.wrappedValue)")
        }
    }
}

// MARK: - AI 观影助手（851 真接 AITranslateConfig 通用 chat，不再是演示原型）

struct CPAIChatMessage: Identifiable {
    enum Role { case assistant, user }
    let id = UUID()
    let role: Role
    let text: String
    /// 851 失败消息可重试（重试重发 lastQuestion851，不重复追加用户气泡）
    var failed851 = false
}

struct CPAIWatchAssistant: View {
    @ObservedObject var vm: CPPlayerViewModel
    let onClose: () -> Void
    /// 820 AI 草稿上提播放页：旋转容器重建不丢未发送的问题
    @Binding var question: String
    @State private var messages: [CPAIChatMessage] = [
        CPAIChatMessage(role: .assistant, text: "你好，我是你的 AI 观影助手。你可以问我剧情、人物关系、台词含义，也可以让我解释当前字幕。"),
        CPAIChatMessage(role: .assistant, text: "我会参考当前影片、集数和播放时间。涉及后续剧情时，你可以先告诉我是否允许剧透。")
    ]
    @State private var allowSpoilers = false
    @State private var sending851 = false
    @State private var lastQuestion851 = ""

    private let suggestions = ["这一段发生了什么？", "解释这句台词", "分析人物关系", "总结前情"]

    var body: some View {
        CPPanelPage(title: "AI 观影助手", subtitle: "理解剧情、解释台词、翻译与总结", onClose: onClose, spacing: 12, trailing: {
            HStack(spacing: 6) {
                Text("剧透").font(.system(size: 12)).foregroundStyle(.white.opacity(0.6))
                Toggle("允许剧透", isOn: $allowSpoilers).labelsHidden().tint(.white).scaleEffect(0.8)
            }
        }, content: {
            ScrollViewReader { proxy in
                VStack(alignment: .leading, spacing: 12) {
                    HStack(spacing: 10) {
                        Image(systemName: "sparkles").font(.system(size: 15, weight: .medium))
                            .frame(width: 32, height: 32)
                            .background(.white.opacity(0.1), in: Circle())
                        VStack(alignment: .leading, spacing: 2) {
                            Text("正在分析：\(vm.movieTitle)").font(.system(size: 15, weight: .semibold)).lineLimit(1)
                            Text("\(vm.currentEpisode?.displayNumber ?? "当前集") · \(vm.currentTimeText) · \(vm.subtitleStatus)")
                                .font(.system(size: CPLayout.subtitleSize)).foregroundStyle(.white.opacity(0.45)).lineLimit(1)
                        }
                        Spacer(minLength: 0)
                    }

                    ForEach(messages) { message in
                        HStack(alignment: .top, spacing: 9) {
                            if message.role == .assistant {
                                Image(systemName: "sparkles")
                                    .font(.system(size: 12, weight: .semibold))
                                    .frame(width: 27, height: 27)
                                    .background(.white.opacity(0.1), in: Circle())
                            } else {
                                Spacer(minLength: 34)
                            }
                            VStack(alignment: .leading, spacing: 6) {
                                Text(message.text)
                                    .font(.system(size: 14))
                                    .foregroundStyle(message.role == .user ? Color.black : Color.white.opacity(0.92))
                                    .padding(12)
                                    .background(message.role == .user ? Color.white : Color.white.opacity(0.075),
                                                in: RoundedRectangle(cornerRadius: 14))
                                if message.failed851 {
                                    Button { retry851() } label: {
                                        Label("重试", systemImage: "arrow.clockwise")
                                            .font(.system(size: 12, weight: .medium))
                                            .padding(.horizontal, 12).frame(height: 30)
                                            .background(.white.opacity(0.1), in: Capsule())
                                    }
                                    .buttonStyle(.plain)
                                    .disabled(sending851)
                                }
                            }
                            if message.role == .assistant { Spacer(minLength: 42) }
                        }
                        .id(message.id)
                    }

                    if sending851 {
                        HStack(spacing: 9) {
                            Image(systemName: "sparkles")
                                .font(.system(size: 12, weight: .semibold))
                                .frame(width: 27, height: 27)
                                .background(.white.opacity(0.1), in: Circle())
                            HStack(spacing: 8) {
                                ProgressView().tint(.white).scaleEffect(0.8)
                                Text("正在思考…").font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
                            }
                            .padding(12)
                            .background(.white.opacity(0.075), in: RoundedRectangle(cornerRadius: 14))
                            Spacer(minLength: 42)
                        }
                    }

                    ScrollView(.horizontal, showsIndicators: false) {
                        HStack(spacing: 8) {
                            ForEach(suggestions, id: \.self) { prompt in
                                // 851 建议问题点按直接发送，不再只填输入框
                                Button { send851(prompt) } label: {
                                    Text(prompt).font(.system(size: 12, weight: .medium))
                                        .padding(.horizontal, 12).frame(height: 32)
                                        .background(.white.opacity(0.07), in: Capsule())
                                }
                                .buttonStyle(.plain)
                                .disabled(sending851)
                                .opacity(sending851 ? 0.4 : 1)
                            }
                        }
                    }
                    Text(AITranslateConfig.shared.isReady
                         ? "由「设置 › AI 翻译」里配置的 \(AITranslateConfig.shared.provider.title) · \(AITranslateConfig.shared.model) 回答，会带上片名、集数与当前进度。"
                         : "还没有配置 AI 服务：到「设置 › AI 翻译」选择厂商并填写 API Key 后即可提问。")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.35))
                }
                .onChange(of: messages.count) { _, _ in
                    if let last = messages.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
                .onChange(of: sending851) { _, on in
                    if on, let last = messages.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }
        }, footer: {
            HStack(spacing: 9) {
                TextField("向 AI 助手提问……", text: $question).tint(.textSelection833)
                    .font(.system(size: 15))
                    .padding(.horizontal, 14)
                    .frame(height: 44)
                    .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 12))
                    .onSubmit { send851(question) }
                Button { send851(question) } label: {
                    Image(systemName: "arrow.up")
                        .font(.system(size: 14, weight: .bold))
                        .foregroundStyle(.black)
                        .frame(width: 44, height: 44)
                        .background(.white, in: Circle())
                }
                .buttonStyle(.plain)
                .accessibilityLabel("发送")
                .disabled(sending851 || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                .opacity(sending851 || question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.4 : 1)
            }
        })
    }

    /// 851 系统提示：带当前片名/集数/进度/字幕状态，剧透开关进 prompt
    private func systemPrompt851() -> String {
        var ctx = "片名：《\(vm.movieTitle)》"
        if let e = vm.currentEpisode {
            ctx += "，\(e.season.isEmpty ? "" : e.season + " ")\(e.displayNumber)"
            if !e.title.isEmpty { ctx += "（\(e.title)）" }
        }
        ctx += "，当前播放进度 \(vm.currentTimeText)"
        if vm.duration > 0 { ctx += " / \(vm.durationText)" }
        ctx += "，字幕：\(vm.subtitleStatus)"
        if let c = vm.controller {
            if !c.secondaryLine.isEmpty { ctx += "，当前副字幕行：「\(c.secondaryLine)」" }
            if c.captioner.running, !c.captioner.original.isEmpty { ctx += "，当前识别台词：「\(c.captioner.original)」" }
        }
        let spoiler = allowSpoilers
            ? "用户已允许剧透，可以讨论后续剧情，但涉及重大反转时先提醒一句。"
            : "用户不允许剧透：只讨论当前播放进度之前已经发生的内容，不要透露、暗示或推测之后的剧情走向；被问到后续时明确说已开启防剧透。"
        return """
        你是 Hark 影音的 AI 观影助手，用简体中文回答，简洁自然，像陪看的朋友，不要用 markdown 标题。
        当前观看上下文：\(ctx)。
        \(spoiler)
        你看不到画面本身，只能依据片名、集数、进度和用户描述推断；不确定时明说不确定，不要编造具体台词或情节细节。
        """
    }

    private func send851(_ raw: String) {
        let text = raw.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty, !sending851 else { return }
        messages.append(CPAIChatMessage(role: .user, text: text))
        question = ""
        lastQuestion851 = text
        request851()
    }

    private func retry851() {
        guard !sending851, !lastQuestion851.isEmpty else { return }
        messages.removeAll { $0.failed851 }
        request851()
    }

    private func request851() {
        sending851 = true
        // 多轮历史只带真实问答（跳过开场白与失败消息），最近 12 条控 token
        let history: [(String, String)] = messages
            .filter { !$0.failed851 }
            .dropFirst(2)
            .suffix(12)
            .map { ($0.role == .user ? "user" : "assistant", $0.text) }
        let system = systemPrompt851()
        Task { @MainActor in
            do {
                let reply = try await AITranslator.chatAssistant851(system: system, history: history)
                messages.append(CPAIChatMessage(role: .assistant,
                                                text: reply.trimmingCharacters(in: .whitespacesAndNewlines)))
            } catch {
                messages.append(CPAIChatMessage(role: .assistant,
                                                text: "没能拿到回答：\(error.localizedDescription)",
                                                failed851: true))
            }
            sending851 = false
        }
    }
}
