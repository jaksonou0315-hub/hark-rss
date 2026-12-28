import SwiftUI
import UIKit

// MARK: - 1.23.255 Phase 3 feature workspaces（字幕搜索中心；906 AI观影助手已删）
// 1.23.261 三个工作区改为底部升起抽屉（固定高度见 CPLayout），标题行固定、内容滚动。字幕搜索接 Hark 在线字幕（射手网 / OpenSubtitles），弹幕接 Hark DanmakuStore；
// 弹幕搜索删无源的社区/外部假筛选，热度按同窗弹幕密度真排序，屏蔽词持久化并滤渲染层。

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
    @State private var searchError933: String?
    @State private var searchGen933 = 0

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
            .disabled(selected == nil || loading)
            .opacity(selected == nil || loading ? 0.4 : 1)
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
                        Button { vm.activePanel = nil; vm.controlsVisible = true; vm.atvMenu917 = .subtitles } label: { cpFilterChipLabel("字幕轨道与翻译", icon: "chevron.right") }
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
        if loading { return "正在搜索字幕…" }
        if let searchError933 { return searchError933 }
        if searched && results.isEmpty { return "没有找到字幕，换个关键词试试。" }
        if !results.isEmpty && filtered.isEmpty { return "没有符合筛选条件的字幕。" }
        return nil
    }

    private func run() {
        let q = query.trimmingCharacters(in: .whitespaces)
        guard !q.isEmpty, vm.controller != nil else { return }
        // 933 新搜索先清旧结果，搜索中旧结果不可误点添加；旧请求回来不覆盖新搜索
        searchGen933 += 1
        let gen933 = searchGen933
        loading = true
        searched = false
        searchError933 = nil
        selectedResult = nil
        results = []
        Task {
            let r = await SubtitleService.search933(q)
            guard gen933 == searchGen933 else { return }
            results = r.results
            searchError933 = r.failure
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
