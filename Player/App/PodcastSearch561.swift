import SwiftUI

// MARK: - 1.23.561 播客搜索页按用户代码包改版（1搜索播客 / 2搜索结果）
// 奶油杂志风同播客首页：大标题「搜索」34 粗 + 搜索胶囊 44（占位「节目、单集、主播」，
// 橙光标 #e0783c，清除钮；HTML 麦克风无真实语音功能未加假钮）。
// 空搜：最近搜索（真历史）/ 按分类找（真实分类）/ 我的订阅封面格。
// 有词：全部/节目/单集/主播胶囊（选中橙填白字），订阅的节目/主播/单集分组组卡
// （圆角 20、行高 72、封面 52、分隔 0.5 左距 78 不贯穿封面），命中词橙高亮，
// 节目行点进节目页、行尾 34 播放钮播最新一集，单集行点播/暂停。
// 推入页（PodcastSearchPage）保留 Apple 播客目录在线搜索与添加；
// 底栏搜索（PodcastSearchView）只搜本地订阅（播客频道只搜播客不变）。
// 518 右滑返回保留。旧平铺列表（全部节目/我的收藏/全部订阅区）删除。

private enum PodSearch561 {
    static let acc = Color(red: 224 / 255, green: 120 / 255, blue: 60 / 255)   // HTML #e0783c
    static let historyKey = "podcast.search.history561"

    static func loadHistory() -> [String] {
        UserDefaults.standard.stringArray(forKey: historyKey) ?? []
    }
    static func record(_ t: String, into history: inout [String]) {
        let v: String = t.trimmingCharacters(in: .whitespaces)
        guard !v.isEmpty else { return }
        history.removeAll { $0 == v }
        history.insert(v, at: 0)
        if history.count > 8 { history = Array(history.prefix(8)) }
        UserDefaults.standard.set(history, forKey: historyKey)
    }
    static func clearHistory(_ history: inout [String]) {
        history = []
        UserDefaults.standard.removeObject(forKey: historyKey)
    }
    /// 命中词橙高亮（HTML mark）
    static func marked(_ text: String, _ t: String) -> AttributedString {
        var out = AttributedString(text)
        guard !t.isEmpty else { return out }
        var search: Range<AttributedString.Index> = out.startIndex..<out.endIndex
        while let r = out[search].range(of: t, options: .caseInsensitive) {
            out[r].foregroundColor = acc
            out[r].font = .system(size: 15, weight: .semibold)
            if r.upperBound >= out.endIndex { break }
            search = r.upperBound..<out.endIndex
        }
        return out
    }
}

private struct PodSearchCore561: View {
    var initial: String
    var onlineEnabled: Bool
    @ObservedObject private var store = PodcastStore.shared
    @ObservedObject private var player = MusicPlayer.shared
    @State private var q = ""
    @State private var tab561: Tab561 = .all
    @State private var history561: [String] = []
    @State private var hits: [PodcastSearchHit] = []
    @State private var searching = false
    @State private var err: String?
    @State private var busy: String?
    @State private var result676: PodImportResult676?
    @State private var openShow676: UUID?
    @State private var lastHit676: PodcastSearchHit?
    @State private var addedId676: UUID?
    @State private var pinyin: [String: String] = [:]
    @State private var searchGen939 = 0
    @State private var appeared939 = false
    @FocusState private var focused: Bool

    private enum Tab561: String, CaseIterable {
        case all = "全部", show = "节目", episode = "单集", host = "主播"
    }

    private var trimmed: String { q.trimmingCharacters(in: .whitespaces) }

    var body: some View {
        PodMeasure { m in
            ScrollView {
                VStack(alignment: .leading, spacing: m.f(20)) {
                    Text("搜索")
                        .font(.system(size: 34, weight: .heavy))
                        .foregroundStyle(PodTheme.ink)
                    field561(m)
                    content561(m)
                }
                .padding(.horizontal, m.f(20))
                .padding(.top, 8)
                .padding(.bottom, 120)
                .frame(maxWidth: m.regular ? 900 : .infinity)
                .frame(maxWidth: .infinity)
            }
            .scrollDismissesKeyboard(.interactively)
            .tapBlankDismissKeyboard801()   // 801 点空白收键盘
            .scrollIndicators(.hidden)
        }
        .sheet(item: $result676) { r in
            PodcastImportResult676View(result: r,
                onPlay: { result676 = nil; playLatest676() },
                onOpen: { id in result676 = nil; DispatchQueue.main.asyncAfter(deadline: .now() + 0.35) { openShow676 = id } },
                onEditLink: { result676 = nil },
                onRetry: { _ in result676 = nil; if let h = lastHit676 { subscribe(h) } })
        }
        .navigationDestination(item: $openShow676) { id in MusicRouteView(route: .podcast(id)) }
        .onAppear {
            history561 = PodSearch561.loadHistory()
            if q.isEmpty && !initial.isEmpty {
                q = initial
                if onlineEnabled { online() }
            } else if initial.isEmpty && !appeared939 {
                focused = true   // 939 返回不重弹键盘
            }
            appeared939 = true
        }
        .task(id: store.shows.map { $0.title + "|" + $0.author }.joined(separator: "\n")) {
            var names: [String] = []
            for s in store.shows { names.append(s.title); names.append(s.author) }
            let uniq: [String] = Array(Set(names.filter { !$0.isEmpty }))
            let built: [String: String] = await Task.detached(priority: .utility) {
                var out: [String: String] = [:]
                for n in uniq { out[n] = PinyinKey.key(n) }
                return out
            }.value
            if !Task.isCancelled { pinyin = built }
        }
    }

    // MARK: 搜索框

    private func field561(_ m: PodMetrics) -> some View {
        HStack(spacing: 8) {
            Image(systemName: "magnifyingglass").foregroundStyle(PodTheme.ink2)
            TextField("节目、单集、主播", text: $q).tint(.textSelection833)
                .focused($focused)
                .submitLabel(.search)
                .onSubmit {
                    PodSearch561.record(trimmed, into: &history561)
                    if onlineEnabled { online() }
                }
                .autocorrectionDisabled()
                .textInputAutocapitalization(.never)
                .font(.system(size: 16))
                .onChange(of: q) { _, _ in
                    // 939 改词旧在线结果立即撤，不冒充新词
                    searchGen939 += 1
                    hits = []; err = nil; searching = false
                }
                .tint(PodSearch561.acc)
            if !q.isEmpty {
                Button { searchGen939 += 1; q = ""; hits = []; err = nil; tab561 = .all } label: {
                    Image(systemName: "xmark.circle.fill")
                        .font(.system(size: 18))
                        .foregroundStyle(PodTheme.ink3)
                        .frame(width: 36, height: 36)
                }
                .buttonStyle(.plain)
                .hit44(4)
                .accessibilityLabel("清除")
            }
        }
        .padding(.leading, 14)
        .frame(height: 44)
        .background {
            PodAddGlassBG(shape: Capsule())
                .overlay { Capsule().stroke(PodSearch561.acc.opacity(focused ? 0.55 : 0.18), lineWidth: 1) }
        }
    }

    // MARK: 内容分发

    @ViewBuilder private func content561(_ m: PodMetrics) -> some View {
        if trimmed.isEmpty {
            empty561(m)
        } else {
            results561(m)
        }
    }

    private func sectionTitle561(_ m: PodMetrics, _ title: String, trailing: String? = nil) -> some View {
        HStack(alignment: .firstTextBaseline) {
            Text(title).font(.system(size: m.f(18), weight: .bold))
                .foregroundStyle(PodTheme.ink)
            Spacer(minLength: 0)
            if let trailing {
                Text(trailing).font(.system(size: m.f(13))).foregroundStyle(PodTheme.ink2)
            }
        }
    }

    private func chip561(_ title: String, on: Bool, icon: String? = nil) -> some View {
        HStack(spacing: 5) {
            if let icon {
                Image(systemName: icon).font(.system(size: 12, weight: .medium))
            }
            Text(title).font(.system(size: 14, weight: on ? .semibold : .regular)).lineLimit(1)
        }
        .foregroundStyle(on ? Color.white : PodTheme.ink)
        .padding(.horizontal, 14)
        .frame(height: 34)
        .background {
            if on {
                Capsule().fill(PodSearch561.acc)
            } else {
                PodAddGlassBG(shape: Capsule(), lite: true)
            }
        }
        .contentShape(Capsule())
        .hit44(5)
    }

    // MARK: 空搜

    @ViewBuilder private func empty561(_ m: PodMetrics) -> some View {
        if !history561.isEmpty {
            VStack(alignment: .leading, spacing: m.f(12)) {
                HStack(alignment: .firstTextBaseline) {
                    Text("最近搜索").font(.system(size: m.f(18), weight: .bold))
                    Spacer(minLength: 0)
                    Button("清除") { PodSearch561.clearHistory(&history561) }
                        .font(.system(size: m.f(13)))
                        .foregroundStyle(PodTheme.ink2)
                        .buttonStyle(.plain)
                        .hit44(6)
                }
                PodFlow(spacing: 10) {
                    ForEach(history561, id: \.self) { h in
                        Button { q = h } label: { chip561(h, on: false, icon: "clock") }
                            .buttonStyle(PodPressStyle())
                    }
                }
            }
        }
        if !categories561.isEmpty {
            VStack(alignment: .leading, spacing: m.f(12)) {
                sectionTitle561(m, "按分类找")
                PodFlow(spacing: 10) {
                    ForEach(categories561, id: \.self) { c in
                        Button {
                            q = c
                            PodSearch561.record(c, into: &history561)
                        } label: { chip561(c, on: false) }
                            .buttonStyle(PodPressStyle())
                    }
                }
            }
        }
        if store.shelf.isEmpty {
            VStack(spacing: 8) {
                Image(systemName: "antenna.radiowaves.left.and.right")
                    .font(.system(size: 26, weight: .medium))
                    .foregroundStyle(PodTheme.ink2.opacity(0.7))
                Text("还没有订阅播客").font(.system(size: m.f(15), weight: .semibold))
                Text(onlineEnabled ? "输入关键词，可以在 Apple 播客目录里找" : "先在播客页添加节目，再回来搜索")
                    .font(.system(size: m.f(12))).foregroundStyle(PodTheme.ink2)
            }
            .frame(maxWidth: .infinity)
            .padding(.vertical, 30)
            .podAddGlass(m.f(22), lite: true)
        } else {
            VStack(alignment: .leading, spacing: m.f(12)) {
                HStack(alignment: .firstTextBaseline) {
                    Text("我的订阅").font(.system(size: m.f(18), weight: .bold))
                    Spacer(minLength: 0)
                    NavigationLink(value: MusicRoute.podcastPage(.shelf("全部"))) {
                        Text("\(store.shelf.count) 个 ›")
                            .font(.system(size: m.f(13)))
                            .foregroundStyle(PodTheme.ink2)
                            .hit44(6)
                    }
                    .buttonStyle(.plain)
                }
                LazyVGrid(columns: subCols561(m), alignment: .leading, spacing: m.f(16)) {
                    ForEach(store.shelf) { s in
                        NavigationLink(value: MusicRoute.podcast(s.id)) {
                            VStack(alignment: .leading, spacing: 6) {
                                MusicCover(cover: s.artwork, size: subSide561(m), corner: m.f(14),
                                           gen: (s.title, s.author))
                                Text(s.title)
                                    .font(.system(size: m.f(13)))
                                    .foregroundStyle(PodTheme.ink)
                                    .lineLimit(1)
                            }
                            .frame(width: subSide561(m), alignment: .leading)
                            .contentShape(Rectangle())
                        }
                        .buttonStyle(PodPressStyle())
                    }
                }
            }
        }
    }

    private var categories561: [String] {
        var seen = Set<String>()
        var out: [String] = []
        for s in store.shelf where s.categoryLabel != "未分类" && seen.insert(s.categoryLabel).inserted {
            out.append(s.categoryLabel)
        }
        return out
    }

    private func subSide561(_ m: PodMetrics) -> CGFloat {
        let w: CGFloat = min(m.width, m.regular ? 900 : m.width) - m.f(40)
        let n: CGFloat = m.regular ? 6 : 4
        return max(56, floor((w - m.f(14) * (n - 1)) / n))
    }
    private func subCols561(_ m: PodMetrics) -> [GridItem] {
        Array(repeating: GridItem(.flexible(), spacing: m.f(14), alignment: .top),
              count: m.regular ? 6 : 4)
    }

    // MARK: 匹配

    private func pinyinHit561(_ name: String, _ qq: String) -> Bool {
        guard let k = pinyin[name], !k.isEmpty else { return false }
        return PinyinKey.match(k, qq)
    }
    private func asciiQuery561() -> String {
        let qq: String = trimmed.lowercased().filter { $0 != " " }
        return (!qq.isEmpty && qq.allSatisfy { $0.isASCII }) ? qq : ""
    }
    private func showHit561(_ s: PodcastShow) -> Bool {
        let t: String = trimmed
        if s.title.localizedCaseInsensitiveContains(t) { return true }
        if s.categoryLabel.localizedCaseInsensitiveContains(t) { return true }
        if let n = s.note, n.localizedCaseInsensitiveContains(t) { return true }
        let qq: String = asciiQuery561()
        return !qq.isEmpty && pinyinHit561(s.title, qq)
    }
    private func hostHit561(_ s: PodcastShow) -> Bool {
        let t: String = trimmed
        if s.author.localizedCaseInsensitiveContains(t) { return true }
        let qq: String = asciiQuery561()
        return !qq.isEmpty && pinyinHit561(s.author, qq)
    }
    private func episodeHits561() -> [PodcastStore.Latest] {
        let t: String = trimmed
        var out: [PodcastStore.Latest] = []
        for s in store.shows {
            for e in s.episodes where e.title.localizedCaseInsensitiveContains(t) {
                out.append(PodcastStore.Latest(show: s, episode: e))
                if out.count >= 60 { return out }
            }
        }
        return out
    }

    // MARK: 结果

    @ViewBuilder private func results561(_ m: PodMetrics) -> some View {
        let shows: [PodcastShow] = store.shows.filter(showHit561)
        let hosts: [PodcastShow] = store.shows.filter { hostHit561($0) && !shows.contains($0) }
        let eps: [PodcastStore.Latest] = episodeHits561()
        HStack(spacing: 10) {
            ForEach(Tab561.allCases, id: \.self) { t in
                Button { tab561 = t } label: { chip561(t.rawValue, on: tab561 == t) }
                    .buttonStyle(PodPressStyle())
            }
            Spacer(minLength: 0)
        }
        if (tab561 == .all || tab561 == .show) && !shows.isEmpty {
            group561(m, title: "订阅的节目 · \(shows.count) 个") {
                ForEach(Array(shows.enumerated()), id: \.element.id) { i, s in
                    if i > 0 { sep561 }
                    showRow561(s, m)
                }
            }
        }
        if (tab561 == .all || tab561 == .host) && !hosts.isEmpty {
            group561(m, title: "主播 · \(hosts.count) 个") {
                ForEach(Array(hosts.enumerated()), id: \.element.id) { i, s in
                    if i > 0 { sep561 }
                    showRow561(s, m)
                }
            }
        }
        if (tab561 == .all || tab561 == .episode) && !eps.isEmpty {
            group561(m, title: "单集 · \(eps.count) 期") {
                ForEach(Array(eps.enumerated()), id: \.element.id) { i, x in
                    if i > 0 { sep561 }
                    episodeRow561(x, m)
                }
            }
        }
        let tabEmpty939: Bool = switch tab561 {
        case .all: shows.isEmpty && hosts.isEmpty && eps.isEmpty
        case .show: shows.isEmpty
        case .episode: eps.isEmpty
        case .host: hosts.isEmpty
        }
        if tabEmpty939 && hits.isEmpty && !searching {
            Text("书架里没有找到「\(trimmed)」")
                .font(.system(size: m.f(14)))
                .foregroundStyle(PodTheme.ink2)
        }
        if onlineEnabled && (tab561 == .all || tab561 == .show) {
            onlineSection561(m)
        }
    }

    private var sep561: some View {
        Rectangle()
            .fill(Color(red: 120 / 255, green: 80 / 255, blue: 50 / 255).opacity(0.14))
            .frame(height: 0.5)
            .padding(.leading, 78)
    }

    private func group561<Content: View>(_ m: PodMetrics, title: String,
                                         @ViewBuilder content: () -> Content) -> some View {
        VStack(alignment: .leading, spacing: m.f(12)) {
            sectionTitle561(m, title)
            VStack(spacing: 0) { content() }
                .podAddGlass(20, lite: true)
        }
    }

    private func playBtn561(now: Bool, action: @escaping () -> Void) -> some View {
        Button(action: action) {
            Image(systemName: now && player.playing ? "pause.fill" : "play.fill")
                .font(.system(size: 13, weight: .semibold))
                .foregroundStyle(PodSearch561.acc)
                .frame(width: 34, height: 34)
                .background(Circle().fill(PodSearch561.acc.opacity(0.12)))
                .hit44(5)
        }
        .buttonStyle(PodPressStyle())
        .accessibilityLabel(now && player.playing ? "暂停" : "播放")
    }

    private func showRow561(_ s: PodcastShow, _ m: PodMetrics) -> some View {
        let now: Bool = s.episodes.first.map { player.current?.id == PodcastStore.trackId($0, s) } ?? false
        return HStack(spacing: 12) {
            NavigationLink(value: MusicRoute.podcast(s.id)) {
                HStack(spacing: 12) {
                    MusicCover(cover: s.artwork, size: 52, corner: 12, gen: (s.title, s.author))
                    VStack(alignment: .leading, spacing: 3) {
                        Text(PodSearch561.marked(s.title, trimmed))
                            .font(.system(size: 15, weight: .medium))
                            .foregroundStyle(PodTheme.ink)
                            .lineLimit(1)
                        Text(PodSearch561.marked(sub561(s), trimmed))
                            .font(.system(size: 13))
                            .foregroundStyle(PodTheme.ink2)
                            .lineLimit(1)
                    }
                    Spacer(minLength: 0)
                }
                .contentShape(Rectangle())
            }
            .buttonStyle(PodPressStyle())
            .simultaneousGesture(TapGesture().onEnded {
                PodSearch561.record(trimmed, into: &history561)
            })
            if !s.episodes.isEmpty {
                playBtn561(now: now) {
                    if now {
                        player.toggle()
                    } else {
                        PodSearch561.record(trimmed, into: &history561)
                        player.play(store.tracks(s), start: 0)
                    }
                }
            }
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 72)
    }

    private func sub561(_ s: PodcastShow) -> String {
        s.author.isEmpty ? s.categoryLabel : s.categoryLabel + " · " + s.author
    }

    private func episodeRow561(_ x: PodcastStore.Latest, _ m: PodMetrics) -> some View {
        let now: Bool = player.current?.id == PodcastStore.trackId(x.episode, x.show)
        return Button {
            if now {
                player.toggle()
            } else {
                PodSearch561.record(trimmed, into: &history561)
                player.play(store.tracks(x.show),
                            start: x.show.episodes.firstIndex(of: x.episode) ?? 0)
            }
        } label: {
            HStack(spacing: 12) {
                MusicCover(cover: x.episode.image ?? x.show.artwork, size: 52, corner: 12,
                           gen: (x.show.title, x.show.author))
                VStack(alignment: .leading, spacing: 3) {
                    Text(PodSearch561.marked(x.episode.title, trimmed))
                        .font(.system(size: 15, weight: .medium))
                        .foregroundStyle(PodTheme.ink)
                        .lineLimit(2).minimumScaleFactor(0.85)
                    Text(epSub561(x))
                        .font(.system(size: 13))
                        .foregroundStyle(PodTheme.ink2)
                        .lineLimit(1)
                }
                Spacer(minLength: 0)
                Image(systemName: now && player.playing ? "pause.fill" : "play.fill")
                    .font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(PodSearch561.acc)
                    .frame(width: 34, height: 34)
                    .background(Circle().fill(PodSearch561.acc.opacity(0.12)))
            }
            .padding(.horizontal, 14)
            .frame(minHeight: 72)
            .contentShape(Rectangle())
        }
        .buttonStyle(PodPressStyle())
    }

    private func epSub561(_ x: PodcastStore.Latest) -> String {
        var parts: [String] = [PodText.showLine(x.show, x.episode)]
        if let mm = PodText.minutes(x.episode.duration) { parts.append(mm) }
        if let r = PodText.remain(PodcastStore.trackId(x.episode, x.show), x.episode.duration) {
            parts.append(r)
        }
        return parts.joined(separator: " · ")
    }

    // MARK: Apple 播客目录（推入页保留）

    @ViewBuilder private func onlineSection561(_ m: PodMetrics) -> some View {
        VStack(alignment: .leading, spacing: m.f(12)) {
            HStack(alignment: .firstTextBaseline) {
                Text("Apple 播客目录").font(.system(size: m.f(18), weight: .bold))
                Spacer(minLength: 0)
                if searching { ProgressView().controlSize(.small) }
            }
            if hits.isEmpty && !searching {
                Button(action: online) {
                    Label("在 Apple 播客目录搜索「\(trimmed)」", systemImage: "magnifyingglass")
                }
                .buttonStyle(PodSecondaryStyle(height: m.f(46)))
            }
            if let err {
                Text(err).font(.system(size: m.f(13))).foregroundStyle(PodTheme.bad)
            }
            if !hits.isEmpty {
                VStack(spacing: 0) {
                    ForEach(Array(hits.enumerated()), id: \.element.id) { i, h in
                        if i > 0 { sep561 }
                        hitRow561(h, m)
                    }
                }
                .podAddGlass(20, lite: true)
            }
        }
    }

    private func hitRow561(_ h: PodcastSearchHit, _ m: PodMetrics) -> some View {
        HStack(spacing: 12) {
            MusicCover(cover: h.artwork, size: 52, corner: 12)
            VStack(alignment: .leading, spacing: 3) {
                Text(PodSearch561.marked(h.title, trimmed))
                    .font(.system(size: 15, weight: .medium))
                    .foregroundStyle(PodTheme.ink)
                    .lineLimit(2).minimumScaleFactor(0.85)
                Text([h.author, h.genre ?? ""].filter { !$0.isEmpty }.joined(separator: " · "))
                    .font(.system(size: 13))
                    .foregroundStyle(PodTheme.ink2)
                    .lineLimit(1)
            }
            Spacer(minLength: 8)
            hitAction561(h)
        }
        .padding(.horizontal, 14)
        .frame(minHeight: 72)
    }

    @ViewBuilder private func hitAction561(_ h: PodcastSearchHit) -> some View {
        if let id = store.subscribed(h.feed) {
            NavigationLink(value: MusicRoute.podcast(id)) {
                Text("已在书架").font(.system(size: 12, weight: .semibold))
                    .foregroundStyle(PodTheme.ink2)
                    .frame(minWidth: 44, minHeight: 44)
            }
            .buttonStyle(.plain)
        } else if busy == h.feed {
            ProgressView().controlSize(.small).frame(width: 44, height: 44)
        } else {
            Button { subscribe(h) } label: {
                Text("添加").font(.system(size: 13, weight: .semibold))
                    .foregroundStyle(Color.white)
                    .padding(.horizontal, 14).frame(minHeight: 33)
                    .background(Capsule().fill(PodSearch561.acc))
                    .frame(minHeight: 44)
            }
            .buttonStyle(PodPressStyle())
        }
    }

    private func online() {
        let t: String = trimmed
        guard !t.isEmpty else { return }
        // 939 代次守卫：新词搜索不被旧任务吞，旧结果不覆盖新词
        searchGen939 += 1
        let gen939 = searchGen939
        searching = true; err = nil
        Task { @MainActor in
            do {
                let r = try await PodcastStore.search(t)
                guard gen939 == searchGen939 else { return }
                hits = r
                if r.isEmpty { err = "Apple 播客目录里没有找到「\(t)」" }
            } catch {
                guard gen939 == searchGen939 else { return }
                err = PodcastStore.mapError(error) == .network ? "网络错误，请检查网络后重试" : "搜索失败"
            }
            if gen939 == searchGen939 { searching = false }
        }
    }

    private func subscribe(_ h: PodcastSearchHit) {
        busy = h.feed
        lastHit676 = h
        PodSearch561.record(trimmed, into: &history561)
        Task {
            do {
                let id = try await store.subscribe(h.feed, artwork: h.artwork, genre: h.genre, via: "Apple Podcasts")
                addedId676 = id
                let s = store.show(id)
                result676 = PodImportResult676(kind: .success(showId: id, title: s?.title ?? h.title,
                    artwork: s?.artwork ?? h.artwork,
                    info: s.map { "\($0.episodes.count) 期 · \(PodcastStore.cadence($0))" } ?? ""))
            } catch {
                result676 = PodImportResult676(kind: .failure(url: h.feed,
                    hint: PodcastStore.mapError(error) == .network ? "网络错误，请检查网络后重试" : "这个节目读不出单集"))
            }
            busy = nil
        }
    }

    private func playLatest676() {
        guard let id = addedId676, let s = store.show(id) else { return }
        let ts = store.tracks(s)
        if !ts.isEmpty { MusicPlayer.shared.play(ts, start: 0) }
    }
}

// MARK: - 入口

/// 推入页搜索（添加页进来，可搜 Apple 目录）
struct PodcastSearchPage: View {
    @Environment(\.dismiss) private var dismiss518
    var initial: String
    var body: some View {
        PodSearchCore561(initial: initial, onlineEnabled: true)
            .podPage("", lake: false)
            .navigationBarBackButtonHidden(true)   // 518 搜索页取消上方返回键
            .searchSwipeBack518 { dismiss518() }
    }
}

/// 底栏搜索（播客频道时只搜播客，407 口径不变）
struct PodcastSearchView: View {
    var body: some View {
        NavigationStack {
            PodSearchCore561(initial: "", onlineEnabled: false)
                .background { PodAddBackground().ignoresSafeArea() }
                .environment(\.colorScheme, .light)
                .foregroundStyle(PodTheme.ink)
                .tint(PodSearch561.acc)
                .navigationTitle("")
                .navigationBarTitleDisplayMode(.inline)
                .navigationBarBackButtonHidden(true)   // 518 无返回键，右滑返回
                .toolbarBackground(.hidden, for: .navigationBar)
                .navigationDestination(for: MusicRoute.self) { MusicRouteView(route: $0) }
                .podToastHost()
                .searchSwipeBackRoot518()
        }
    }
}
