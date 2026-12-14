import SwiftUI
import UIKit

// MARK: - 1.23.255 Phase 3 feature workspaces（弹幕搜索中心 / 字幕搜索中心 / AI 观影助手）
// 大面板外观照 Phase3。字幕搜索接 Hark 在线字幕（射手网 / OpenSubtitles），弹幕接 Hark DanmakuStore；
// AI 观影助手、社区弹幕、弹幕热度排序 Hark 没有后端，保留 Phase3 自带的「未接入」提示。

@MainActor
func cpWorkspaceHeader(icon: String, title: String, subtitle: String, onClose: @escaping () -> Void) -> some View {
    HStack(spacing: 12) {
        Image(systemName: icon)
            .font(.system(size: 18, weight: .medium))
            .frame(width: 42, height: 42)
            .background(.white.opacity(0.09), in: RoundedRectangle(cornerRadius: 13))
        VStack(alignment: .leading, spacing: 4) {
            Text(title).font(.system(size: 18, weight: .semibold))
            Text(subtitle).font(.system(size: 10)).foregroundStyle(.white.opacity(0.48))
        }
        Spacer()
        Button(action: onClose) {
            Image(systemName: "xmark")
                .font(.system(size: 12, weight: .semibold))
                .frame(width: 32, height: 32)
                .background(.white.opacity(0.08), in: Circle())
        }
        .buttonStyle(.plain)
    }
}

/// Phase3 filterMenu 的胶囊样式（Hark 加的「字幕设置」「导入」等入口也用它）
@MainActor
func cpFilterChipLabel(_ text: String, icon: String = "chevron.down") -> some View {
    HStack(spacing: 5) {
        Text(text)
        Image(systemName: icon).font(.system(size: 8, weight: .bold))
    }
    .font(.system(size: 10, weight: .medium))
    .padding(.horizontal, 10).padding(.vertical, 8)
    .background(.white.opacity(0.07), in: Capsule())
}

extension View {
    /// Phase3 三个工作区共用的深色玻璃大面板
    func cpWorkspaceStyle() -> some View {
        self
            .padding(22)
            .foregroundStyle(.white)
            .background(.ultraThinMaterial, in: RoundedRectangle(cornerRadius: 24))
            .overlay(RoundedRectangle(cornerRadius: 24).stroke(.white.opacity(0.12), lineWidth: 1))
            .frame(maxHeight: .infinity)
    }
}

// MARK: - 弹幕搜索中心

struct CPDanmakuHit: Identifiable {
    let id: Int
    let text: String
    let source: String
    let time: Double
}

struct CPDanmakuSearchCenter: View {
    @ObservedObject var vm: CPPlayerViewModel
    @ObservedObject var store: DanmakuStore
    let onClose: () -> Void
    @State private var query = ""
    @State private var source = "全部来源"
    @State private var sort = "时间顺序"
    @State private var blockedWords = ["剧透", "广告"]
    @State private var newBlockedWord = ""
    @State private var filtered: [CPDanmakuHit] = []
    @State private var total = 0

    private let sources = ["全部来源", "社区弹幕", "外部弹幕"]
    private let limit = 300

    var body: some View {
        VStack(spacing: 0) {
            cpWorkspaceHeader(
                icon: "text.bubble.fill",
                title: "弹幕搜索中心",
                subtitle: "搜索、定位和管理当前影片的弹幕",
                onClose: onClose
            )
            HStack(spacing: 12) {
                Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.48))
                TextField("搜索弹幕内容、关键词……", text: $query)
                    .textInputAutocapitalization(.never)
                    .autocorrectionDisabled()
                if !query.isEmpty {
                    Button { query = "" } label: {
                        Image(systemName: "xmark.circle.fill").foregroundStyle(.white.opacity(0.4))
                    }
                }
            }
            .font(.system(size: 14))
            .padding(14)
            .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
            .padding(.top, 18)

            HStack(spacing: 8) {
                ForEach(sources, id: \.self) { item in
                    Button { source = item } label: {
                        Text(item)
                            .font(.system(size: 12, weight: .medium))
                            .foregroundStyle(source == item ? Color.black : Color.white.opacity(0.72))
                            .padding(.horizontal, 13).padding(.vertical, 9)
                            .background(source == item ? Color.white : Color.white.opacity(0.07), in: Capsule())
                    }.buttonStyle(.plain)
                }
                Spacer()
                // Hark：弹幕源（dandanplay 兼容服务器）与显示设置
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
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                        .padding(9).background(.white.opacity(0.07), in: Capsule())
                }
                Button { vm.togglePanel(.danmakuSettings) } label: {
                    Label("显示设置", systemImage: "slider.horizontal.3")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                        .padding(9).background(.white.opacity(0.07), in: Capsule())
                }
                .buttonStyle(.plain)
                Menu {
                    Button("时间顺序") { sort = "时间顺序" }
                    Button("热度优先") {
                        sort = "热度优先"
                        vm.statusMessage = "弹幕热度数据尚未接入，仍按时间顺序显示。"
                    }
                } label: {
                    Label(sort, systemImage: "arrow.up.arrow.down")
                        .font(.system(size: 11, weight: .medium))
                        .foregroundStyle(.white.opacity(0.7))
                        .padding(9).background(.white.opacity(0.07), in: Capsule())
                }
            }
            .padding(.top, 14)

            HStack {
                VStack(alignment: .leading, spacing: 3) {
                    Text("搜索结果").font(.system(size: 16, weight: .semibold))
                    Text("\(countText)条匹配弹幕 · 当前 \(vm.currentTimeText)")
                        .font(.system(size: 11)).foregroundStyle(.white.opacity(0.45))
                }
                Spacer()
                Text(vm.danmakuMode)
                    .font(.system(size: 11, weight: .medium))
                    .padding(.horizontal, 10).padding(.vertical, 6)
                    .background(.white.opacity(0.08), in: Capsule())
            }
            .padding(.top, 22)

            ScrollView {
                LazyVStack(spacing: 0) {
                    if filtered.isEmpty {
                        Text(emptyText)
                            .font(.system(size: 12)).foregroundStyle(.white.opacity(0.45))
                            .frame(maxWidth: .infinity).padding(.vertical, 24)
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
                                        .font(.system(size: 9)).foregroundStyle(.white.opacity(0.4))
                                }
                                .frame(width: 56)
                                VStack(alignment: .leading, spacing: 5) {
                                    Text(item.text).font(.system(size: 13, weight: .medium)).foregroundStyle(.white)
                                    Text(item.source).font(.system(size: 10)).foregroundStyle(.white.opacity(0.42))
                                }
                                Spacer()
                                Image(systemName: "arrow.up.right")
                                    .font(.system(size: 11, weight: .semibold))
                                    .foregroundStyle(.white.opacity(0.42))
                            }
                            .padding(.vertical, 13)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(.plain)
                        Divider().overlay(.white.opacity(0.07))
                    }
                }
            }
            .padding(.top, 8)
            .frame(maxHeight: .infinity)

            Divider().overlay(.white.opacity(0.1)).padding(.vertical, 14)
            HStack(alignment: .center) {
                VStack(alignment: .leading, spacing: 4) {
                    Text("屏蔽词管理").font(.system(size: 13, weight: .semibold))
                    Text("命中屏蔽词的弹幕不出现在搜索结果中")
                        .font(.system(size: 10)).foregroundStyle(.white.opacity(0.42))
                }
                Spacer()
                HStack(spacing: 6) {
                    TextField("添加词语", text: $newBlockedWord)
                        .font(.system(size: 11)).frame(width: 92)
                    Button {
                        let word = newBlockedWord.trimmingCharacters(in: .whitespacesAndNewlines)
                        if !word.isEmpty && !blockedWords.contains(word) { blockedWords.append(word) }
                        newBlockedWord = ""
                    } label: {
                        Image(systemName: "plus")
                            .font(.system(size: 11, weight: .bold))
                            .frame(width: 28, height: 28)
                            .background(.white, in: Circle()).foregroundStyle(.black)
                    }
                }
                .padding(7).background(.white.opacity(0.07), in: Capsule())
            }
            HStack(spacing: 7) {
                ForEach(blockedWords, id: \.self) { word in
                    HStack(spacing: 5) {
                        Text(word)
                        Button { blockedWords.removeAll { $0 == word } } label: {
                            Image(systemName: "xmark").font(.system(size: 8, weight: .bold))
                        }
                    }
                    .font(.system(size: 10))
                    .padding(.horizontal, 9).padding(.vertical, 6)
                    .background(.white.opacity(0.08), in: Capsule())
                }
                Spacer()
                Text("不支持发送弹幕").font(.system(size: 10)).foregroundStyle(.white.opacity(0.35))
            }
            .padding(.top, 10)
        }
        .cpWorkspaceStyle()
        .onAppear(perform: recompute)
        .onChange(of: query) { _, _ in recompute() }
        .onChange(of: source) { _, _ in recompute() }
        .onChange(of: blockedWords) { _, _ in recompute() }
        .onChange(of: store.comments.count) { _, _ in recompute() }
    }

    private var countText: String {
        total > filtered.count ? "\(filtered.count)+ " : "\(filtered.count) "
    }

    private var emptyText: String {
        if source == "社区弹幕" { return "自建社区弹幕尚未接入。" }
        if !vm.danmakuEnabled { return "弹幕已关闭，可在「显示设置」中开启。" }
        if store.searching { return "正在匹配弹幕…" }
        if store.comments.isEmpty { return store.status.isEmpty ? "当前没有已加载的弹幕" : store.status }
        return "没有匹配的弹幕"
    }

    /// 只在搜索条件 / 弹幕列表变化时过滤（不在 body 里扫几千条弹幕）
    private func recompute() {
        guard source != "社区弹幕" else { filtered = []; total = 0; return }
        let q = query.trimmingCharacters(in: .whitespaces)
        let words = blockedWords
        let name = store.current?.server ?? "外部弹幕"
        var out: [CPDanmakuHit] = []
        var count = 0
        for (i, c) in store.comments.enumerated() {
            guard q.isEmpty || c.text.localizedCaseInsensitiveContains(q) else { continue }
            guard !words.contains(where: { c.text.localizedCaseInsensitiveContains($0) }) else { continue }
            count += 1
            if out.count < limit { out.append(CPDanmakuHit(id: i, text: c.text, source: name, time: c.t)) }
        }
        out.sort { $0.time < $1.time }
        filtered = out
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
    @State private var query = ""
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
        VStack(spacing: 0) {
            cpWorkspaceHeader(
                icon: "captions.bubble.fill",
                title: "字幕搜索中心",
                subtitle: "查找外挂字幕、管理本地字幕和翻译方式",
                onClose: onClose
            )
            HStack(spacing: 10) {
                Image(systemName: "magnifyingglass").foregroundStyle(.white.opacity(0.45))
                TextField("搜索影片名、字幕语言或关键词", text: $query)
                    .font(.system(size: 13))
                    .textInputAutocapitalization(.never)
                    .submitLabel(.search)
                    .onSubmit { run() }
                if loading { ProgressView().tint(.white).scaleEffect(0.8) }
            }
            .padding(14).background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 13))
            .padding(.top, 18)

            HStack(spacing: 10) {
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
                Spacer()
                Text("\(filtered.count) 个结果").font(.system(size: 11)).foregroundStyle(.white.opacity(0.45))
            }
            .padding(.top, 14)

            HStack {
                Text("推荐字幕").font(.system(size: 16, weight: .semibold))
                Spacer()
                Text("射手网 / OpenSubtitles").font(.system(size: 10)).foregroundStyle(.white.opacity(0.4))
            }
            .padding(.top, 22)

            ScrollView {
                LazyVStack(spacing: 9) {
                    if let note = emptyNote {
                        Text(note)
                            .font(.system(size: 12)).foregroundStyle(.white.opacity(0.5))
                            .multilineTextAlignment(.center)
                            .frame(maxWidth: .infinity).padding(.vertical, 24)
                    }
                    ForEach(filtered) { item in
                        Button { selectedResult = item.id } label: {
                            HStack(spacing: 12) {
                                RoundedRectangle(cornerRadius: 10)
                                    .fill(.white.opacity(0.07))
                                    .frame(width: 42, height: 42)
                                    .overlay(Image(systemName: "captions.bubble").font(.system(size: 16)))
                                VStack(alignment: .leading, spacing: 4) {
                                    Text(item.title).font(.system(size: 13, weight: .semibold)).lineLimit(1)
                                    Text("\(Self.format(item)) · \(item.provider)").font(.system(size: 10)).foregroundStyle(.white.opacity(0.45))
                                }
                                Spacer()
                                Text(item.language).font(.system(size: 10, weight: .medium)).foregroundStyle(.white.opacity(0.62))
                                Image(systemName: selectedResult == item.id ? "checkmark.circle.fill" : "chevron.right")
                                    .font(.system(size: 13)).foregroundStyle(.white.opacity(0.6))
                            }
                            .padding(13)
                            .background(selectedResult == item.id ? Color.white.opacity(0.12) : Color.white.opacity(0.045),
                                        in: RoundedRectangle(cornerRadius: 14))
                        }
                        .buttonStyle(.plain)
                    }
                }
            }
            .padding(.top, 12)
            .frame(maxHeight: .infinity)

            HStack(spacing: 10) {
                VStack(alignment: .leading, spacing: 3) {
                    Text(selected.map { "已选择：\($0.title)" } ?? "选择一个字幕资源")
                        .font(.system(size: 12, weight: .semibold))
                        .lineLimit(1)
                    Text("添加后自动下载、转为 UTF-8 并切换到这条字幕")
                        .font(.system(size: 10)).foregroundStyle(.white.opacity(0.4))
                }
                Spacer()
                Button {
                    if let s = selected, let c = vm.controller {
                        Task { await c.loadOnline(s) }
                        onClose()
                    }
                } label: {
                    Text("添加字幕")
                        .font(.system(size: 12, weight: .semibold))
                        .foregroundStyle(.black)
                        .padding(.horizontal, 18).padding(.vertical, 11)
                        .background(.white, in: Capsule())
                }
                .buttonStyle(.plain)
                .disabled(selected == nil)
                .opacity(selected == nil ? 0.4 : 1)
            }
            .padding(14)
            .background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 15))
            .padding(.top, 14)
        }
        .cpWorkspaceStyle()
        .onAppear {
            if let q = Self.pendingQuery, !q.isEmpty {
                Self.pendingQuery = nil
                query = q
                run()
            } else if query.isEmpty, let c = vm.controller {
                query = c.searchQuery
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

// MARK: - AI 观影助手（Hark 没有问答后端：保留 Phase3 的演示 / 未接入提示）

struct CPAIChatMessage: Identifiable {
    enum Role { case assistant, user }
    let id = UUID()
    let role: Role
    let text: String
}

struct CPAIWatchAssistant: View {
    @ObservedObject var vm: CPPlayerViewModel
    let onClose: () -> Void
    @State private var question = ""
    @State private var messages: [CPAIChatMessage] = [
        CPAIChatMessage(role: .assistant, text: "你好，我是你的 AI 观影助手。你可以问我剧情、人物关系、台词含义，也可以让我解释当前字幕。"),
        CPAIChatMessage(role: .assistant, text: "我会参考当前影片、集数和播放时间。涉及后续剧情时，你可以先告诉我是否允许剧透。")
    ]
    @State private var allowSpoilers = false

    private let suggestions = ["这一段发生了什么？", "解释这句台词", "分析人物关系", "总结前情"]

    var body: some View {
        VStack(spacing: 0) {
            cpWorkspaceHeader(
                icon: "sparkles",
                title: "AI 观影助手",
                subtitle: "理解剧情、解释台词、翻译与总结",
                onClose: onClose
            )
            HStack(spacing: 10) {
                ZStack {
                    Circle().fill(.white.opacity(0.1)).frame(width: 42, height: 42)
                    Image(systemName: "sparkles").font(.system(size: 17, weight: .medium))
                }
                VStack(alignment: .leading, spacing: 3) {
                    Text("正在分析：\(vm.movieTitle)").font(.system(size: 12, weight: .semibold)).lineLimit(1)
                    Text("\(vm.currentEpisode?.displayNumber ?? "当前集") · \(vm.currentTimeText) · \(vm.subtitleStatus)")
                        .font(.system(size: 10)).foregroundStyle(.white.opacity(0.45))
                }
                Spacer()
                Toggle("允许剧透", isOn: $allowSpoilers).labelsHidden().tint(.white)
                Text("剧透").font(.system(size: 10)).foregroundStyle(.white.opacity(0.6))
            }
            .padding(13).background(.white.opacity(0.06), in: RoundedRectangle(cornerRadius: 14))
            .padding(.top, 17)

            ScrollViewReader { proxy in
                ScrollView {
                    LazyVStack(alignment: .leading, spacing: 12) {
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
                                Text(message.text)
                                    .font(.system(size: 13))
                                    .foregroundStyle(message.role == .user ? Color.black : Color.white.opacity(0.92))
                                    .padding(12)
                                    .background(message.role == .user ? Color.white : Color.white.opacity(0.075),
                                                in: RoundedRectangle(cornerRadius: 15))
                                if message.role == .assistant { Spacer(minLength: 42) }
                            }
                            .id(message.id)
                        }
                    }
                    .padding(.vertical, 16)
                }
                .onChange(of: messages.count) { _, _ in
                    if let last = messages.last { withAnimation { proxy.scrollTo(last.id, anchor: .bottom) } }
                }
            }
            .frame(maxHeight: .infinity)

            VStack(alignment: .leading, spacing: 9) {
                Text("你可以试试").font(.system(size: 10, weight: .semibold)).foregroundStyle(.white.opacity(0.42))
                ScrollView(.horizontal, showsIndicators: false) {
                    HStack(spacing: 7) {
                        ForEach(suggestions, id: \.self) { prompt in
                            Button { question = prompt } label: {
                                Text(prompt).font(.system(size: 10, weight: .medium))
                                    .padding(.horizontal, 11).padding(.vertical, 8)
                                    .background(.white.opacity(0.07), in: Capsule())
                            }.buttonStyle(.plain)
                        }
                    }
                }
                HStack(spacing: 9) {
                    TextField("向 AI 助手提问……", text: $question, axis: .vertical)
                        .font(.system(size: 13))
                        .lineLimit(1...4)
                        .padding(12)
                        .background(.white.opacity(0.07), in: RoundedRectangle(cornerRadius: 14))
                        .onSubmit(send)
                    Button(action: send) {
                        Image(systemName: "arrow.up")
                            .font(.system(size: 14, weight: .bold))
                            .foregroundStyle(.black)
                            .frame(width: 42, height: 42)
                            .background(.white, in: Circle())
                    }
                    .buttonStyle(.plain)
                    .disabled(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty)
                    .opacity(question.trimmingCharacters(in: .whitespacesAndNewlines).isEmpty ? 0.4 : 1)
                }
                Text("演示模式：当前回复由本地占位逻辑生成。接入 AI API 后，需传入影片元数据、字幕片段和时间戳。")
                    .font(.system(size: 9)).foregroundStyle(.white.opacity(0.35))
            }
            .padding(.top, 12)
        }
        .cpWorkspaceStyle()
    }

    private func send() {
        let text = question.trimmingCharacters(in: .whitespacesAndNewlines)
        guard !text.isEmpty else { return }
        messages.append(CPAIChatMessage(role: .user, text: text))
        let spoiler = allowSpoilers ? "已允许剧透。" : "我会避免透露当前进度之后的剧情。"
        let response = "收到。我会结合《\(vm.movieTitle)》\(vm.currentEpisode?.displayNumber ?? "当前集")、\(vm.currentTimeText) 的上下文来分析。\(spoiler) 当前是交互原型，接入 AI 服务后即可返回针对“\(text)”的真实回答。"
        messages.append(CPAIChatMessage(role: .assistant, text: response))
        question = ""
    }
}
