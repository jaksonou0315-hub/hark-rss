import SwiftUI

// MARK: - 1.23.277 添加播客（05–19）：选择方式 → 粘贴链接（识别类型 / 已在书架提示）→ 正在识别 → 识别结果 →
// 导入预览（设置选项 / 分类 / 备注）→ 添加成功；另有 已添加过 / 暂不支持该平台 / 网络错误 / 链接无法识别 四张页。
// 能识别的：RSS 地址（含节目官网里 <link rel=alternate> 指向的 RSS）、Apple 播客链接（公开 iTunes lookup 拿 RSS）。
// 小宇宙 / Spotify / 喜马拉雅等拿不到公开 RSS：显示「暂不支持该平台」，可改用 RSS 导入。不登录、不走第三方代理。

enum PodAddStep: Equatable {
    case choose, input, recognizing, result, preview, success, duplicate
    case failed(PodcastAddError)
}

/// 导入预览 / 编辑共用的设置
struct PodOptions: Equatable {
    var onShelf = true
    var auto = true
    var fav = false
    var category = ""
    var note = ""

    init() {}

    init(show s: PodcastShow) {
        onShelf = s.onShelf
        auto = s.auto
        fav = s.isFav
        if let c = s.category, !c.isEmpty {
            category = c
        } else if let g = s.genre, !g.isEmpty {
            category = PodcastGenre.zh(g)
        }
        note = s.note ?? ""
    }

    func apply(to s: inout PodcastShow) {
        s.hidden = onShelf ? nil : true
        s.autoUpdate = auto ? nil : false
        s.favorite = fav ? true : nil
        let c: String = category.trimmingCharacters(in: .whitespacesAndNewlines)
        s.category = c.isEmpty ? nil : c
        let n: String = note.trimmingCharacters(in: .whitespacesAndNewlines)
        s.note = n.isEmpty ? nil : n
    }
}

struct PodcastAddFlow: View {
    var rssOnly: Bool
    @ObservedObject private var store = PodcastStore.shared
    @Environment(\.dismiss) private var dismiss
    @State private var step: PodAddStep
    @State private var rssMode: Bool
    @State private var link = ""
    @State private var found: PodcastShow?
    @State private var dupe: PodcastShow?
    @State private var opts = PodOptions()
    @State private var addedId: UUID?
    @State private var task: Task<Void, Never>?
    @State private var showHelp = false
    @State private var updatingDupe = false
    @FocusState private var focused: Bool

    init(rssOnly: Bool) {
        self.rssOnly = rssOnly
        _step = State(initialValue: rssOnly ? .input : .choose)
        _rssMode = State(initialValue: rssOnly)
    }

    var body: some View {
        PodMeasure { m in
            ScrollView {
                stepView(m)
                    .frame(maxWidth: m.regular ? 600 : .infinity)
                    .frame(maxWidth: .infinity)
                    .padding(.horizontal, m.f(20))
                    .padding(.top, m.f(16))
                    .padding(.bottom, 120)
            }
            .scrollDismissesKeyboard(.interactively)
        }
        .podPage("")
        .navigationBarBackButtonHidden(true)
        .toolbar {
            ToolbarItem(placement: .topBarLeading) {
                Button(action: back) {
                    Image(systemName: "chevron.left").font(.system(size: 17, weight: .semibold))
                        .frame(width: 44, height: 44)
                        .podGlassCircle()
                }
                .buttonStyle(PodPressStyle())
                .accessibilityLabel("返回")
            }
            ToolbarItem(placement: .principal) {
                VStack(spacing: 6) {
                    Text(title).font(.headline)
                    if let i = dotIndex { PodStepDots(index: i) }
                }
            }
        }
        .sheet(isPresented: $showHelp) { PodLinkHelpSheet() }
        .onDisappear { task?.cancel() }
    }

    private var title: String {
        switch step {
        case .choose: return "添加播客"
        case .input: return "输入链接"
        case .result: return "识别结果"
        case .preview: return "导入预览"
        default: return ""
        }
    }

    private var dotIndex: Int? {
        switch step {
        case .choose: return 0
        case .input: return 1
        case .recognizing, .result: return 2
        case .preview: return 3
        case .success: return 4
        default: return nil
        }
    }

    @ViewBuilder private func stepView(_ m: PodMetrics) -> some View {
        switch step {
        case .choose: chooseView(m)
        case .input: inputView(m)
        case .recognizing: PodRecognizing(m: m)
        case .result: resultView(m)
        case .preview: previewView(m)
        case .success: successView(m)
        case .duplicate: duplicateView(m)
        case .failed(let e): failedView(e, m)
        }
    }

    private func go(_ s: PodAddStep) {
        withAnimation(.easeInOut(duration: 0.25)) { step = s }
    }

    private func back() {
        switch step {
        case .choose: dismiss()
        case .input: if rssOnly { dismiss() } else { go(.choose) }
        case .recognizing: task?.cancel(); go(.input)
        case .result, .duplicate, .failed: go(.input)
        case .preview: go(.result)
        case .success: dismiss()
        }
    }

    // MARK: 1 选择方式

    private func chooseView(_ m: PodMetrics) -> some View {
        VStack(spacing: m.f(14)) {
            Image(systemName: "waveform")
                .font(.system(size: m.f(34), weight: .medium))
                .foregroundStyle(PodTheme.acc)
                .frame(width: m.f(96), height: m.f(96))
                .podGlass(m.f(26))
                .padding(.top, m.f(16))
            Text("选择添加方式").font(.system(size: m.f(34), weight: .bold)).padding(.top, m.f(14))
            Text("支持多种链接，轻松导入").font(.system(size: m.f(17))).foregroundStyle(PodTheme.ink2)
            VStack(spacing: m.f(16)) {
                Button { rssMode = false; go(.input) } label: {
                    PodOptionCard(icon: "link", title: "平台分享链接", desc: "支持 Apple Podcasts 链接 · 智能解析", m: m)
                }
                .buttonStyle(PodPressStyle())
                Button { rssMode = true; go(.input) } label: {
                    PodOptionCard(icon: "dot.radiowaves.up.forward", title: "RSS Feed 链接", desc: "输入 RSS 地址，直接导入", m: m)
                }
                .buttonStyle(PodPressStyle())
                NavigationLink(value: MusicRoute.podcastPage(.search(""))) {
                    PodOptionCard(icon: "magnifyingglass", title: "搜索播客目录", desc: "在 Apple 播客目录里按名字找", m: m)
                }
                .buttonStyle(PodPressStyle())
            }
            .padding(.top, m.f(24))
            HStack(spacing: m.f(18)) {
                NavigationLink(value: MusicRoute.podcastPage(.opml)) { Text("导入 OPML").frame(minHeight: 44) }
                Rectangle().fill(PodTheme.line).frame(width: 1, height: 18)
                NavigationLink(value: MusicRoute.podcastPage(.history)) { Text("导入记录").frame(minHeight: 44) }
            }
            .font(.system(size: m.f(17)))
            .foregroundStyle(PodTheme.acc)
            .buttonStyle(.plain)
            .padding(.top, m.f(24))
        }
    }

    // MARK: 2 粘贴链接

    private func inputView(_ m: PodMetrics) -> some View {
        let kind: PodcastLinkKind = PodcastStore.classify(link)
        let existing: PodcastShow? = store.existing(forLink: link)
        return VStack(spacing: m.f(16)) {
            PodGlowIcon(icon: "link", m: m)
            Text("粘贴播客链接").font(.system(size: m.f(34), weight: .bold))
            Text(rssMode ? "输入节目的 RSS 地址，通常以 .xml 或 /feed 结尾" : "支持 Apple Podcasts 分享链接或 RSS 地址；小宇宙、Spotify 等平台暂不能直接导入")
                .font(.system(size: m.f(16))).foregroundStyle(PodTheme.ink2).multilineTextAlignment(.center)
            linkField(m).padding(.top, m.f(12))
            if kind != .empty {
                HStack(spacing: 10) {
                    Text("识别为").font(.system(size: m.f(15))).foregroundStyle(PodTheme.ink2)
                    PodBadge(text: kind.label, dot: kind.ok ? PodTheme.good : PodTheme.bad)
                    Spacer()
                }
                .padding(.horizontal, 4)
            }
            if let ex = existing { PodDupeNotice(show: ex, m: m) }
            Button(action: recognize) { Text("识别链接") }
                .buttonStyle(PodPrimaryStyle(height: m.f(60), enabled: kind != .empty && existing == nil))
                .disabled(kind == .empty)
                .padding(.top, m.f(12))
            Button { showHelp = true } label: {
                Label("如何获取链接？", systemImage: "info.circle").font(.system(size: m.f(16))).frame(minHeight: 44)
            }
            .buttonStyle(.plain)
            .foregroundStyle(PodTheme.ink2)
            PodSupportedLinks(m: m).padding(.top, m.f(12))
        }
    }

    private func linkField(_ m: PodMetrics) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "link").foregroundStyle(PodTheme.ink2)
            TextField(rssMode ? "https://example.com/feed.xml" : "请输入链接…", text: $link)
                .focused($focused)
                .keyboardType(.URL)
                .textInputAutocapitalization(.never)
                .autocorrectionDisabled()
                .submitLabel(.go)
                .onSubmit(recognize)
                .font(.system(size: m.f(17)))
            if !link.isEmpty {
                Button { link = "" } label: { Image(systemName: "xmark").frame(width: 44, height: 44) }
                    .buttonStyle(.plain).accessibilityLabel("清除")
            }
            Button { if let s = UIPasteboard.general.string { link = s.trimmed } } label: {
                Image(systemName: "doc.on.clipboard").frame(width: 44, height: 44)
            }
            .buttonStyle(.plain)
            .accessibilityLabel("粘贴")
        }
        .padding(.leading, 18).padding(.trailing, 6)
        .frame(minHeight: max(56, m.f(64)))
        .background {
            Capsule().fill(Color.black.opacity(0.3))
                .overlay { Capsule().stroke(PodTheme.acc.opacity(focused ? 0.8 : 0.35), lineWidth: 1) }
        }
    }

    private func recognize() {
        let raw: String = link.trimmed
        guard !raw.isEmpty else { return }
        focused = false
        if let ex = store.existing(forLink: raw) { dupe = ex; go(.duplicate); return }
        go(.recognizing)
        task?.cancel()
        task = Task {
            do {
                let s: PodcastShow = try await PodcastStore.recognize(raw)
                guard !Task.isCancelled, step == .recognizing else { return }
                if let exId = store.subscribed(s.feed), let ex = store.show(exId) { dupe = ex; go(.duplicate); return }
                found = s
                opts = PodOptions(show: s)
                go(.result)
            } catch {
                guard !Task.isCancelled, step == .recognizing else { return }
                go(.failed(PodcastStore.mapError(error)))
            }
        }
    }

    // MARK: 3 识别结果

    @ViewBuilder private func resultView(_ m: PodMetrics) -> some View {
        if let s = found {
            VStack(spacing: m.f(14)) {
                MusicCover(cover: s.artwork, size: min(m.f(270), 320), corner: m.f(30), gen: (s.title, s.author))
                    .shadow(color: Color.black.opacity(0.5), radius: 20, y: 12)
                Text(s.title).font(.system(size: m.f(32), weight: .bold)).multilineTextAlignment(.center).padding(.top, m.f(10))
                if !s.author.isEmpty {
                    Text("主理人：" + s.author).font(.system(size: m.f(17))).foregroundStyle(PodTheme.ink2).multilineTextAlignment(.center)
                }
                HStack(spacing: 8) {
                    PodBadge(text: s.viaLabel)
                    if let g = s.genre { PodBadge(text: PodcastGenre.zh(g), dot: nil, outline: true) }
                }
                PodStats(show: s, m: m).padding(.vertical, m.f(8))
                PodSummaryCard(text: s.summary ?? "这个节目没有填写简介。", m: m)
                Button { go(.preview) } label: { Text("确认添加") }
                    .buttonStyle(PodPrimaryStyle(height: m.f(60)))
                    .padding(.top, m.f(14))
            }
        }
    }

    // MARK: 4 导入预览

    @ViewBuilder private func previewView(_ m: PodMetrics) -> some View {
        if let s = found {
            VStack(alignment: .leading, spacing: m.f(20)) {
                HStack(alignment: .center, spacing: m.f(18)) {
                    MusicCover(cover: s.artwork, size: m.f(130), corner: m.f(22), gen: (s.title, s.author))
                    VStack(alignment: .leading, spacing: 6) {
                        Text(s.title).font(.system(size: m.f(26), weight: .bold)).lineLimit(2)
                        if !s.author.isEmpty { Text("主理人：" + s.author).font(.system(size: m.f(16))).foregroundStyle(PodTheme.ink2).lineLimit(1) }
                        Text("已更新：" + PodText.ago(s.latestDate)).font(.system(size: m.f(16))).foregroundStyle(PodTheme.ink2)
                    }
                }
                PodFactsCard(show: s, m: m)
                PodOptionsForm(opts: $opts, m: m)
                Button(action: doAdd) { Text("添加到我的播客") }
                    .buttonStyle(PodPrimaryStyle(height: m.f(60)))
                    .padding(.top, m.f(8))
            }
        }
    }

    private func doAdd() {
        guard var s = found else { return }
        opts.apply(to: &s)
        let via: String = s.viaLabel
        addedId = store.add(s, via: via, link: s.link ?? PodcastStore.normalized(link))
        go(.success)
    }

    // MARK: 5 添加成功

    private func successView(_ m: PodMetrics) -> some View {
        let name: String = found?.title ?? "播客"
        return VStack(spacing: m.f(16)) {
            Image(systemName: "checkmark")
                .font(.system(size: m.f(40), weight: .bold))
                .foregroundStyle(PodTheme.accInk)
                .frame(width: m.f(150), height: m.f(150))
                .background(Circle().fill(PodTheme.acc).shadow(color: PodTheme.acc.opacity(0.45), radius: 30))
                .padding(.top, m.f(70))
            Text("添加成功！").font(.system(size: m.f(34), weight: .bold)).padding(.top, m.f(14))
            Text(opts.onShelf ? "已将「\(name)」\n加入你的播客书架" : "已添加「\(name)」\n（没有放到首页书架）")
                .font(.system(size: m.f(17))).foregroundStyle(PodTheme.ink2).multilineTextAlignment(.center).lineSpacing(4)
            VStack(spacing: m.f(14)) {
                Button(action: startListening) { Text("开始收听") }
                    .buttonStyle(PodPrimaryStyle(height: m.f(60)))
                if let id = addedId {
                    NavigationLink(value: MusicRoute.podcast(id)) { Text("查看播客") }
                        .buttonStyle(PodSecondaryStyle(height: m.f(60)))
                }
                Button { dismiss() } label: { Text("返回书架") }
                    .buttonStyle(PodSecondaryStyle(height: m.f(60)))
            }
            .padding(.top, m.f(30))
        }
    }

    private func startListening() {
        guard let id = addedId, let s = store.show(id) else { return }
        let ts: [MusicTrack] = store.tracks(s)
        guard !ts.isEmpty else { return }
        MusicPlayer.shared.play(ts, start: 0)
        dismiss()
    }

    // MARK: 已添加过（16）

    @ViewBuilder private func duplicateView(_ m: PodMetrics) -> some View {
        if let s = dupe {
            VStack(spacing: m.f(16)) {
                MusicCover(cover: s.artwork, size: m.f(220), corner: m.f(30), gen: (s.title, s.author))
                    .overlay(alignment: .bottomTrailing) {
                        Image(systemName: "music.note")
                            .font(.system(size: m.f(22), weight: .semibold))
                            .foregroundStyle(PodTheme.accInk)
                            .frame(width: m.f(64), height: m.f(64))
                            .background(Circle().fill(PodTheme.acc).overlay { Circle().stroke(PodTheme.bg, lineWidth: 4) })
                            .offset(x: m.f(14), y: m.f(14))
                    }
                    .padding(.top, m.f(60))
                Text("你已经添加过这个播客").font(.system(size: m.f(30), weight: .bold)).multilineTextAlignment(.center).padding(.top, m.f(20))
                Text(dupeText(s)).font(.system(size: m.f(17))).foregroundStyle(PodTheme.ink2).multilineTextAlignment(.center)
                VStack(spacing: m.f(14)) {
                    NavigationLink(value: MusicRoute.podcast(s.id)) { Text("打开播客") }
                        .buttonStyle(PodPrimaryStyle(height: m.f(60)))
                    Button { go(.input) } label: { Text("返回") }
                        .buttonStyle(PodSecondaryStyle(height: m.f(60)))
                    Button { updateDupe(s.id) } label: {
                        HStack(spacing: 8) {
                            if updatingDupe { ProgressView().controlSize(.small) }
                            Text("仍要更新信息")
                        }
                        .font(.system(size: m.f(17))).foregroundStyle(PodTheme.acc).frame(minHeight: 44)
                    }
                    .buttonStyle(.plain)
                    .disabled(updatingDupe)
                }
                .padding(.top, m.f(16))
            }
        }
    }

    private func dupeText(_ s: PodcastShow) -> String {
        var t: String = "「\(s.title)」已在你的书架中"
        if let d = s.added { t += " · 添加于 " + PodText.monthDay(d) }
        return t
    }

    private func updateDupe(_ id: UUID) {
        updatingDupe = true
        Task {
            do { try await store.refresh(id); PodToast.shared.show("已更新节目信息") }
            catch { PodToast.shared.show("更新失败：" + PodcastStore.failText(error)) }
            updatingDupe = false
        }
    }

    // MARK: 错误（17–19）

    private func failedView(_ e: PodcastAddError, _ m: PodMetrics) -> some View {
        let info: (icon: String, title: String, desc: String) = errorInfo(e)
        let unsupported: Bool = { if case .unsupported = e { return true }; return false }()
        return VStack(spacing: m.f(16)) {
            Image(systemName: info.icon)
                .font(.system(size: m.f(36), weight: .regular))
                .foregroundStyle(PodTheme.acc)
                .frame(width: m.f(130), height: m.f(130))
                .background { Circle().stroke(PodTheme.acc, lineWidth: 2).shadow(color: PodTheme.acc.opacity(0.5), radius: 14) }
                .padding(.top, m.f(110))
            Text(info.title).font(.system(size: m.f(30), weight: .bold)).padding(.top, m.f(14))
            Text(info.desc).font(.system(size: m.f(17))).foregroundStyle(PodTheme.ink2).multilineTextAlignment(.center).lineSpacing(4)
            VStack(spacing: m.f(14)) {
                Button(action: recognize) { Text("重试") }
                    .buttonStyle(PodPrimaryStyle(height: m.f(60)))
                if unsupported {
                    Button { rssMode = true; link = ""; go(.input) } label: { Text("改用 RSS 导入") }
                        .buttonStyle(PodSecondaryStyle(height: m.f(60)))
                } else {
                    Button { go(.input) } label: { Text("返回") }
                        .buttonStyle(PodSecondaryStyle(height: m.f(60)))
                }
            }
            .padding(.top, m.f(24))
        }
    }

    private func errorInfo(_ e: PodcastAddError) -> (icon: String, title: String, desc: String) {
        switch e {
        case .unsupported(let n):
            return ("nosign", "暂不支持该平台", "\(n) 节目暂时不能直接导入\n可以改用节目的 RSS 地址添加")
        case .network:
            return ("wifi.slash", "网络错误", "网络连接不稳定\n请检查网络后重试")
        case .unrecognized:
            return ("exclamationmark", "链接无法识别", "请检查链接是否正确\n或尝试其他方式添加")
        }
    }
}

// MARK: - 小部件

struct PodStepDots: View {
    var index: Int
    var body: some View {
        HStack(spacing: 5) {
            ForEach(0..<5, id: \.self) { i in
                Capsule()
                    .fill(i == index ? PodTheme.acc : PodTheme.ink.opacity(i < index ? 0.55 : 0.25))
                    .frame(width: i == index ? 20 : 6, height: 6)
            }
        }
        .accessibilityElement()
        .accessibilityLabel("第 \(index + 1) 步，共 5 步")
    }
}

struct PodGlowIcon: View {
    var icon: String
    var m: PodMetrics
    var body: some View {
        Image(systemName: icon)
            .font(.system(size: m.f(30), weight: .semibold))
            .foregroundStyle(PodTheme.acc)
            .frame(width: m.f(96), height: m.f(96))
            .background(Circle().fill(RadialGradient(colors: [PodTheme.acc.opacity(0.16), Color.clear], center: .center, startRadius: 4, endRadius: m.f(48))))
    }
}

struct PodOptionCard: View {
    var icon: String
    var title: String
    var desc: String
    var m: PodMetrics
    var body: some View {
        HStack(spacing: m.f(16)) {
            Image(systemName: icon).font(.system(size: m.f(24))).foregroundStyle(PodTheme.acc).frame(width: m.f(36))
            VStack(alignment: .leading, spacing: 6) {
                Text(title).font(.system(size: m.f(20), weight: .bold))
                Text(desc).font(.system(size: m.f(15))).foregroundStyle(PodTheme.ink2).multilineTextAlignment(.leading)
            }
            Spacer(minLength: 6)
            Image(systemName: "chevron.right").foregroundStyle(PodTheme.ink2)
        }
        .padding(.horizontal, m.f(20)).padding(.vertical, m.f(20))
        .frame(maxWidth: .infinity, minHeight: 64, alignment: .leading)
        .podGlass(m.f(34))
        .contentShape(Rectangle())
    }
}

/// 输入时就发现已在书架（15）
struct PodDupeNotice: View {
    var show: PodcastShow
    var m: PodMetrics
    var body: some View {
        HStack(spacing: 12) {
            Image(systemName: "music.note").foregroundStyle(PodTheme.acc)
            Text("「\(show.title)」已在你的书架中").font(.system(size: m.f(16))).foregroundStyle(PodTheme.acc).lineLimit(2)
            Spacer(minLength: 8)
            NavigationLink(value: MusicRoute.podcast(show.id)) {
                Text("打开").font(.system(size: m.f(16), weight: .bold)).foregroundStyle(PodTheme.acc).frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.plain)
        }
        .padding(.horizontal, m.f(20)).padding(.vertical, 6)
        .background {
            RoundedRectangle(cornerRadius: m.f(26), style: .continuous).fill(PodTheme.acc.opacity(0.08))
                .overlay { RoundedRectangle(cornerRadius: m.f(26), style: .continuous).stroke(PodTheme.acc.opacity(0.6), lineWidth: 1) }
        }
    }
}

/// 支持的链接格式（设计里「点一条示例试试」：示例都是假数据，这里改成格式说明）
struct PodSupportedLinks: View {
    var m: PodMetrics
    private let rows: [(String, String)] = [
        ("Apple Podcasts", "podcasts.apple.com/cn/podcast/…/id123456789"),
        ("RSS Feed", "example.com/podcast/feed.xml"),
        ("节目官网", "页面里带 RSS 链接的官网地址"),
        ("小宇宙 · 暂不支持", "xiaoyuzhoufm.com/podcast/…"),
        ("Spotify · 暂不支持", "open.spotify.com/show/…"),
    ]
    var body: some View {
        VStack(alignment: .leading, spacing: m.f(12)) {
            Text("支持的链接格式").font(.system(size: m.f(16))).foregroundStyle(PodTheme.ink2)
            ForEach(rows.indices, id: \.self) { i in
                let r: (String, String) = rows[i]
                VStack(alignment: .leading, spacing: 3) {
                    Text(r.0).font(.system(size: m.f(16), weight: .bold))
                    Text(r.1).font(.system(size: m.f(14), design: .monospaced)).foregroundStyle(PodTheme.ink2).lineLimit(1).truncationMode(.middle)
                }
                .padding(.horizontal, m.f(18)).padding(.vertical, m.f(12))
                .frame(maxWidth: .infinity, alignment: .leading)
                .podGlass(m.f(22), lite: true)
            }
        }
    }
}

struct PodRecognizing: View {
    var m: PodMetrics
    @State private var spin = false
    var body: some View {
        VStack(spacing: m.f(14)) {
            ZStack {
                Circle().stroke(PodTheme.acc.opacity(0.35), lineWidth: 1.5)
                Circle().trim(from: 0, to: 0.22)
                    .stroke(PodTheme.acc, style: StrokeStyle(lineWidth: 2, lineCap: .round))
                    .rotationEffect(.degrees(spin ? 360 : 0))
                Image(systemName: "waveform").font(.system(size: m.f(40), weight: .medium)).foregroundStyle(PodTheme.acc)
            }
            .frame(width: m.f(190), height: m.f(190))
            .padding(.top, m.f(130))
            Text("正在识别链接…").font(.system(size: m.f(30), weight: .bold)).padding(.top, m.f(30))
            Text("请稍候片刻").font(.system(size: m.f(17))).foregroundStyle(PodTheme.ink2)
        }
        .frame(maxWidth: .infinity)
        .onAppear { withAnimation(.linear(duration: 1.4).repeatForever(autoreverses: false)) { spin = true } }
    }
}

struct PodStats: View {
    var show: PodcastShow
    var m: PodMetrics
    var body: some View {
        HStack(spacing: 0) {
            stat("\(show.episodes.count)", "节目数")
            Rectangle().fill(PodTheme.line).frame(width: 1, height: m.f(48))
            stat(PodcastStore.avgMinutes(show).map { "\($0) 分" } ?? "—", "单集时长")
            Rectangle().fill(PodTheme.line).frame(width: 1, height: m.f(48))
            stat(PodText.ago(show.latestDate), "更新")
        }
    }
    private func stat(_ v: String, _ k: String) -> some View {
        VStack(spacing: 6) {
            Text(v).font(.system(size: m.f(24), weight: .bold)).lineLimit(1).minimumScaleFactor(0.6)
            Text(k).font(.system(size: m.f(14))).foregroundStyle(PodTheme.ink2)
        }
        .frame(maxWidth: .infinity)
    }
}

struct PodSummaryCard: View {
    var text: String
    var m: PodMetrics
    @State private var open = true
    var body: some View {
        VStack(alignment: .leading, spacing: m.f(12)) {
            Button { withAnimation(.easeOut(duration: 0.2)) { open.toggle() } } label: {
                HStack {
                    Text("播客简介").font(.system(size: m.f(18), weight: .bold))
                    Spacer()
                    Image(systemName: open ? "chevron.up" : "chevron.down").foregroundStyle(PodTheme.ink2)
                }
                .frame(minHeight: 44)
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            if open {
                Text(text).font(.system(size: m.f(16))).foregroundStyle(PodTheme.ink2).lineSpacing(4).lineLimit(8)
            }
        }
        .padding(.horizontal, m.f(22)).padding(.vertical, m.f(10))
        .padding(.bottom, open ? m.f(10) : 0)
        .podGlass(m.f(26))
    }
}

/// 共 N 集 / 单集时长 / 更新频率
struct PodFactsCard: View {
    var show: PodcastShow
    var m: PodMetrics
    var body: some View {
        VStack(spacing: 0) {
            row("line.3.horizontal", "共 \(show.episodes.count) 集")
            Rectangle().fill(PodTheme.line).frame(height: 0.6)
            row("clock", PodcastStore.avgMinutes(show).map { "单集时长约 \($0) 分钟" } ?? "单集时长未知")
            Rectangle().fill(PodTheme.line).frame(height: 0.6)
            row("calendar", "更新频率：" + PodcastStore.cadence(show))
        }
        .padding(.horizontal, m.f(22))
        .podGlass(m.f(26))
    }
    private func row(_ icon: String, _ t: String) -> some View {
        HStack(spacing: 14) {
            Image(systemName: icon).foregroundStyle(PodTheme.acc).frame(width: 22)
            Text(t).font(.system(size: m.f(17)))
            Spacer()
        }
        .frame(minHeight: max(48, m.f(58)))
    }
}

/// 设置选项 / 分类 / 备注（导入预览和编辑共用）
struct PodOptionsForm: View {
    @Binding var opts: PodOptions
    var m: PodMetrics
    @ObservedObject private var store = PodcastStore.shared
    @State private var customOpen = false
    @State private var customText = ""
    @State private var extra: [String] = []

    var body: some View {
        VStack(alignment: .leading, spacing: m.f(14)) {
            Text("设置选项").font(.system(size: m.f(20), weight: .bold))
            settings
            Text("分类").font(.system(size: m.f(20), weight: .bold)).padding(.top, m.f(8))
            PodFlow(spacing: 10) {
                ForEach(categoryChoices, id: \.self) { c in
                    Button { opts.category = opts.category == c ? "" : c } label: { PodChip(title: c, on: opts.category == c, height: m.f(50)) }
                        .buttonStyle(PodPressStyle())
                }
                Button { customText = ""; customOpen = true } label: { PodChip(title: "＋ 自定义", dashed: true, height: m.f(50)) }
                    .buttonStyle(PodPressStyle())
            }
            HStack(alignment: .firstTextBaseline, spacing: 6) {
                Text("备注").font(.system(size: m.f(20), weight: .bold))
                Text("（可选）").font(.system(size: m.f(15))).foregroundStyle(PodTheme.ink2)
            }
            .padding(.top, m.f(8))
            noteEditor
        }
        .alert("自定义分类", isPresented: $customOpen) {
            TextField("分类名", text: $customText)
            Button("好") {
                let t: String = customText.trimmed
                if !t.isEmpty { if !extra.contains(t) { extra.append(t) }; opts.category = t }
            }
            Button("取消", role: .cancel) {}
        }
    }

    private var settings: some View {
        VStack(spacing: 0) {
            toggleRow("添加到我的播客", "出现在首页书架", isOn: $opts.onShelf)
            Rectangle().fill(PodTheme.line).frame(height: 0.6)
            toggleRow("自动更新", "有新节目时自动为你更新", isOn: $opts.auto)
            Rectangle().fill(PodTheme.line).frame(height: 0.6)
            Button { opts.fav.toggle() } label: {
                HStack {
                    VStack(alignment: .leading, spacing: 4) {
                        Text("收藏").font(.system(size: m.f(18)))
                        Text("收藏后出现在书架「收藏」里").font(.system(size: m.f(14))).foregroundStyle(PodTheme.ink2)
                    }
                    Spacer()
                    Image(systemName: opts.fav ? "star.fill" : "star").font(.system(size: m.f(22)))
                        .foregroundStyle(opts.fav ? PodTheme.acc : PodTheme.ink)
                }
                .padding(.vertical, m.f(14))
                .contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .accessibilityAddTraits(opts.fav ? .isSelected : [])
        }
        .padding(.horizontal, m.f(22))
        .podGlass(m.f(26))
    }

    private func toggleRow(_ t: String, _ sub: String, isOn: Binding<Bool>) -> some View {
        Toggle(isOn: isOn) {
            VStack(alignment: .leading, spacing: 4) {
                Text(t).font(.system(size: m.f(18)))
                Text(sub).font(.system(size: m.f(14))).foregroundStyle(PodTheme.ink2)
            }
        }
        .tint(PodTheme.acc)
        .padding(.vertical, m.f(14))
    }

    private var categoryChoices: [String] {
        var out: [String] = PodcastGenre.presets
        for s in store.shows { if let c = s.category, !c.isEmpty, !out.contains(c) { out.append(c) } }
        for c in extra where !out.contains(c) { out.append(c) }
        if !opts.category.isEmpty, !out.contains(opts.category) { out.insert(opts.category, at: 0) }
        return out
    }

    private var noteEditor: some View {
        ZStack(alignment: .topLeading) {
            if opts.note.isEmpty {
                Text("添加一些备注…").font(.system(size: m.f(17))).foregroundStyle(PodTheme.ink3)
                    .padding(.horizontal, 5).padding(.vertical, 8)
                    .allowsHitTesting(false)
            }
            TextEditor(text: $opts.note)
                .font(.system(size: m.f(17)))
                .scrollContentBackground(.hidden)
        }
        .frame(minHeight: m.f(110))
        .padding(m.f(14))
        .background { RoundedRectangle(cornerRadius: m.f(24), style: .continuous).fill(Color.black.opacity(0.3)) }
        .overlay { RoundedRectangle(cornerRadius: m.f(24), style: .continuous).stroke(PodTheme.ring, lineWidth: 0.8) }
    }
}

/// 如何获取链接（14）
struct PodLinkHelpSheet: View {
    @Environment(\.dismiss) private var dismiss
    private let items: [(String, String)] = [
        ("Apple Podcasts", "打开节目页，点右上角「···」→「拷贝链接」。"),
        ("RSS 地址", "在节目官网或主播简介里找「RSS」，复制以 .xml 或 /feed 结尾的地址；也可以直接贴节目官网，页面里带 RSS 链接的能自动找到。"),
        ("小宇宙", "小宇宙不提供公开 RSS，暂时不能直接导入；可以在节目官网或主播简介里找 RSS 地址。"),
        ("Spotify", "Spotify 独家节目没有公开 RSS；非独家节目可以在 Apple 播客或节目官网找到 RSS。"),
    ]
    var body: some View {
        ScrollView {
            VStack(alignment: .leading, spacing: 0) {
                Text("如何获取链接？").font(.title2.bold()).padding(.top, 28).padding(.bottom, 12)
                ForEach(items.indices, id: \.self) { i in
                    let it: (String, String) = items[i]
                    VStack(alignment: .leading, spacing: 6) {
                        Text(it.0).font(.headline).foregroundStyle(PodTheme.acc)
                        Text(it.1).font(.subheadline).foregroundStyle(PodTheme.ink2)
                    }
                    .padding(.vertical, 14)
                    Rectangle().fill(PodTheme.line).frame(height: 0.6)
                }
                Button { dismiss() } label: { Text("知道了") }
                    .buttonStyle(PodPrimaryStyle(height: 54))
                    .padding(.top, 24)
            }
            .padding(.horizontal, 24)
            .padding(.bottom, 24)
        }
        .foregroundStyle(PodTheme.ink)
        .podSheet([.medium, .large])
    }
}
