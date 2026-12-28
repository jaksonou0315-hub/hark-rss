import SwiftUI

// MARK: - 音乐 / 有声书 / 播客 / 环境音（1.22.96）
// 文件源里长按文件夹 ›「添加到音乐库」› 选目录里的内容。
// 音乐：进专辑 / 歌手 / 歌曲。有声书、播客：每个子文件夹一本，按文件名顺序播，记住每集听到哪里（只存本机）。
// 环境音：单曲循环。

/// 文件源长按菜单里的「添加到音乐库」子菜单
struct MusicAddMenu: View {
    var source: MediaSource
    var dir: RemoteFile?
    var title = "添加到音乐库"
    var done: (String) -> Void

    var body: some View {
        let cur = MusicStore.shared.folderKind(source, dir)
        LockedMenu {
            Section("目录里的内容") {
                ForEach(MusicKind.folderKinds) { k in
                    Button { done(MusicStore.shared.addFolder(source: source, dir: dir, kind: k)) } label: {
                        Label(k.title, systemImage: cur == k ? "checkmark" : k.icon)
                    }
                }
            }
        } label: { Label(cur == nil ? title : "音乐库（\(cur!.title)）", systemImage: "music.note.list") }
    }
}

/// 音乐库里已添加的文件夹改类型
struct MusicKindPicker: View {
    var folder: MusicFolder
    var body: some View {
        LockedMenu {
            ForEach(MusicKind.folderKinds) { k in
                Button { MusicStore.shared.setKind(folder, k) } label: {
                    Label(k.title, systemImage: folder.k == k ? "checkmark" : k.icon)
                }
            }
        } label: { Label("目录里的内容：\(folder.k.title)", systemImage: folder.k.icon) }
    }
}

enum BookProgress {
    @MainActor static func text(_ a: MusicAlbum) -> String {
        let r = MusicResume.shared
        let done = a.tracks.filter { r.finished($0.id) }.count
        if done == a.tracks.count, done > 0 { return "已听完 · \(a.tracks.count) 集" }
        if let id = r.last[a.id], let i = a.tracks.firstIndex(where: { $0.id == id }) { return "听到第 \(i + 1) 集 · 共 \(a.tracks.count) 集" }
        return "\(a.tracks.count) 集"
    }

    /// 继续听：最近那一集没听完就接着听，听完了就下一集
    @MainActor static func resumeIndex(_ a: MusicAlbum) -> Int? {
        let r = MusicResume.shared
        guard let id = r.last[a.id], let i = a.tracks.firstIndex(where: { $0.id == id }) else { return nil }
        if r.finished(id) { return i + 1 < a.tracks.count ? i + 1 : nil }
        return i
    }
}


/// 1.23.665 集名解析：去掉书名/广播剧/SxxExx 前缀，代码单独一行（只影响显示）
struct EpisodeTitle665 {
    let code: String?
    let name: String

    init(raw: String, bookTitle: String) {
        var s = raw.trimmingCharacters(in: .whitespaces)
        for p in [bookTitle, bookTitle.displayBookTitle664, "广播剧", "有声剧", "有声书"] where !p.isEmpty && s.hasPrefix(p) {
            s = String(s.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
        }
        for p in ["广播剧", "有声剧"] where s.hasPrefix(p) {
            s = String(s.dropFirst(p.count)).trimmingCharacters(in: .whitespaces)
        }
        if let r = s.range(of: #"^S\d{1,2}E\d{1,3}"#, options: .regularExpression) {
            code = String(s[r]); s = String(s[r.upperBound...])
        } else { code = nil }
        s = s.trimmingCharacters(in: CharacterSet(charactersIn: " ·・-—"))
        s = s.replacingOccurrences(of: #"\s*[·・]\s*"#, with: " · ", options: .regularExpression)
        s = s.replacingOccurrences(of: "(", with: "（").replacingOccurrences(of: ")", with: "）")
        name = s.isEmpty ? raw : s
    }
}

/// 有声书 / 播客 / 环境音的一本
struct MusicBookView: View {
    var albumId: String
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var bookStore = MusicStore.books      // 1.23.188 书在有声书库，变了也要刷新
    @ObservedObject private var player = MusicPlayer.shared
    @ObservedObject private var resume = MusicResume.shared
    @State private var edit: MusicAlbum?
    @State private var editTrack: MusicTrack?
    @State private var pickPhoto = false
    @State private var onlineCover = false
    @State private var showMenu555 = false
    @State private var episode555: MusicTrack?
    // 1.23.268 同专辑页：模糊封面 + 主色遮罩静态背景（BackgroundCrossfade，不叠电影级图层），标题区逐项淡入上移，章节行逐行出现
    @State private var shown = false
    @Environment(\.accessibilityReduceMotion) private var reduceMotion
    @Environment(\.horizontalSizeClass) private var hSize442
    private var bid: String { store.renamedBooks[albumId] ?? albumId }

    /// 1.23.268 推入时（点封面那一刻）就预取模糊背景 + 主色和大图，背景和 zoom 同步出现
    init(albumId: String) {
        self.albumId = albumId
        let cover = MusicStore.shared.album(MusicStore.shared.renamedBooks[albumId] ?? albumId)?.cover
        AlbumLook.prefetch(cover)
        ArtworkPrefetch.hero(cover)
    }

    var body: some View {
        ZStack(alignment: .top) {
            BackgroundCrossfade(key: store.album(bid)?.cover ?? "", navy: true) // 1.23.447 背景海军蓝，封面本体保留
                .ignoresSafeArea()
        ScrollView {
            if let a = store.album(bid) {
                let k = a.tracks.first.map { store.kind(of: $0) } ?? .audiobook
                // 1.23.112：和专辑页一样的大海报，铺满屏宽、顶到最上方、底部渐隐，下拉放大
                let w = Device.windowSize.width
                // 1.23.442 iPad 适配：大海报原来铺满屏宽高到 680，iPad 上巨幅；regular 宽屏限宽 720 / 限高 520 居中
                let wide442 = hSize442 == .regular && w > 560
                let heroW = wide442 ? min(w, 720) : w
                let heroH = wide442 ? min(heroW * 0.68, 460) : min(w * 1.08, 600) // 1.23.118 大海报加高（用户选图 2）
                // 1.23.268 底部渐隐到模糊封面背景（原来渐变到一块主色）
                MusicCoverFill(cover: a.cover)
                    .frame(width: heroW, height: heroH)
                    .clipped()
                    .frame(maxWidth: .infinity)
                    .mask(LinearGradient(stops: [.init(color: .white, location: 0.55), .init(color: .white.opacity(0.45), location: 0.82),
                                                 .init(color: .clear, location: 1)], startPoint: .top, endPoint: .bottom))
                    .modifier(StretchyHero(height: heroH))
                VStack(spacing: 12) {
                    VStack(spacing: 3) {
                        Text(a.title.isEmpty ? "未命名" : a.title).font(.system(size: 20, weight: .bold)).multilineTextAlignment(.center)
                            .shadow(color: .black.opacity(0.35), radius: 8, y: 2)
                            .musicStagger(shown, 0, reduceMotion)
                        if a.artist != "未知歌手" {
                            // 1.23.268 作者 / 播音文字可点 → 汇集同一人的有声书和播客
                            NavigationLink(value: MusicRoute.bookPerson(a.artist)) {
                                HStack(spacing: 4) { Text(a.artist); Image(systemName: "chevron.right").font(.caption.bold()) }
                                    .foregroundStyle(.secondary)
                            }
                            .buttonStyle(.plain)
                            .musicStagger(shown, 1, reduceMotion)
                        }
                        Text(k.spoken ? BookProgress.text(a) : "\(a.tracks.count) 个 · 单曲循环").font(.caption).foregroundStyle(.secondary)
                            .musicStagger(shown, 2, reduceMotion)
                    }
                    Group {
                    if k.spoken {
                        // 1.23.665 两个主按钮：继续播放白底黑字、从第1集白12%去玻璃亮边，高48
                        HStack(spacing: 10) {
                            if let i = BookProgress.resumeIndex(a) {
                                Button { player.play(a.tracks, start: i) } label: {
                                    Label("继续播放 第 \(i + 1) 集", systemImage: "play.fill")
                                        .font(.system(size: 16, weight: .bold))
                                        .foregroundStyle(.black)
                                        .lineLimit(1)
                                        .frame(maxWidth: .infinity, minHeight: 48)
                                        .background(Capsule().fill(.white))
                                }
                                .buttonStyle(.plain)
                            }
                            Button { player.play(a.tracks) } label: {
                                Label("从第 1 集", systemImage: "backward.end.fill")
                                    .font(.system(size: 15, weight: .semibold))
                                    .foregroundStyle(.white)
                                    .lineLimit(1)
                                    .frame(maxWidth: .infinity, minHeight: 48)
                                    .background(Capsule().fill(.white.opacity(0.12)))
                            }
                            .buttonStyle(.plain)
                        }
                    } else {
                        Button { player.play(a.tracks) } label: {
                            Label("播放", systemImage: "play.fill").frame(maxWidth: .infinity)
                        }
                        .glassButton()
                        .controlSize(.regular)
                    }
                    }
                    .musicStagger(shown, 3, reduceMotion)
                    LazyVStack(spacing: 0) {
                        ForEach(Array(a.tracks.enumerated()), id: \.element.id) { i, t in
                            Group {
                                row(t, i: i, spoken: k.spoken, bookTitle: a.title) { player.play(a.tracks, start: i) }
                                Divider().overlay(.white.opacity(0.08)).padding(.leading, 32)   // 665 分隔线从序号右侧开始
                            }
                            .musicRowIn(shown, i, reduceMotion)      // 1.23.268 标题块之后逐行出现（前 12 行错开）
                        }
                    }
                }
                .padding(14)
                .frame(maxWidth: wide442 ? 680 : .infinity)
                .frame(maxWidth: .infinity)
                .padding(.top, -76)
                .padding(.bottom, 90)
            } else {
                ContentUnavailableView("不存在", systemImage: "book.closed")
            }
        }
        }
        .onAppear { if !shown { shown = true } }
        .navigationBarTitleDisplayMode(.inline)
        .toolbar {
            if store.album(bid) != nil {
                ToolbarItem(placement: .topBarTrailing) {
                    // 1.23.555 详情页三点改底部弹窗（原 BookMenu 18 项滚动）
                    Button {
                        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                            showMenu555 = true
                        }
                    } label: { Image(systemName: "ellipsis") }.accessibilityLabel("更多")
                }
            }
        }
        .overlay {
            if showMenu555, let a = store.album(bid) {
                MusicSheet552(tint: AudiobookSheet555.tint,
                              glass787: true, onClose: { closeMenu555() }) {
                    BookSheet555(book: a,
                                 onEdit: { edit = a },
                                 onCover: { pickPhoto = true },
                                 onOnlineCover: { onlineCover = true },
                                 run: { _, a in runMenu555(a) })   // 941 本地宿主延迟必执行，不分型吞动作
                }
            }
            if let t = episode555, let a = store.album(bid) {
                MusicSheet552(tint: AudiobookSheet555.tint,
                              glass787: true, onClose: { closeEpisode555() }) {
                    EpisodeSheet555(track: t, bookTitle: a.title,
                                    onEdit: { editTrack = t },
                                    run: { _, a in runEpisode555(a) })
                }
                .id(t.id)
            }
        }
        .sheet(item: $edit) { b in BookEditSheet(book: b) { _ in }.sheetSize623(.large, corner787: 38) }
        .sheet(item: $editTrack) { t in TrackEditSheet(track: t).sheetSize623(.large, corner787: 38) }
        .sheet(isPresented: $onlineCover) {
            if let a = store.album(bid) { CoverPickerView(albumKey: a.id, album: a.title, artist: a.artist).sheetSize623(.fixed, corner787: 38) } // 608 无档位短列表补三分之一可上拉
        }
        .modifier(BookCoverPhotoPicker(isPresented: $pickPhoto, bookId: bid))
        .ignoresSafeArea(edges: .top)
        .environment(\.colorScheme, .dark)
        .toolbarBackground(.hidden, for: .navigationBar)
        .hideTopEdge()
    }

    private func closeMenu555() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { showMenu555 = false }
    }

    private func runMenu555(_ action: @escaping () -> Void) {
        closeMenu555()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { action() }   // 623 等系统 sheet 收完再推页/弹呈现
    }

    private func closeEpisode555() {
        withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) { episode555 = nil }
    }

    private func runEpisode555(_ action: @escaping () -> Void) {
        closeEpisode555()
        DispatchQueue.main.asyncAfter(deadline: .now() + 0.45) { action() }   // 623 等系统 sheet 收完再推页/弹呈现
    }

    private func row(_ t: MusicTrack, i: Int, spoken: Bool, bookTitle: String, play: @escaping () -> Void) -> some View {
        let isCur = player.current?.id == t.id
        let done = spoken && resume.finished(t.id)
        let prog = spoken ? resume.progress(t.id) : nil
        let accent665 = Color(red: 0.79, green: 0.75, blue: 1.0)
        let parsed665 = EpisodeTitle665(raw: t.title, bookTitle: bookTitle)
        let btn555 = Button(action: play) {
            HStack(spacing: 12) {
                if spoken {
                    // 665 单集行：序号20、当前紫蓝、集名16/600、代码12单独行、进度紫蓝、时长13等宽
                    Text("\(i + 1)")
                        .font(.system(size: 14).monospacedDigit())
                        .foregroundStyle(isCur ? accent665 : .white.opacity(0.45))
                        .frame(width: 20)
                    VStack(alignment: .leading, spacing: 3) {
                        Text(parsed665.name)
                            .font(.system(size: 16, weight: .semibold))
                            .foregroundStyle(isCur ? accent665 : (done ? .white.opacity(0.55) : .white))
                            .lineLimit(1)
                        if let code = parsed665.code {
                            Text(code).font(.system(size: 12)).foregroundStyle(.white.opacity(0.45))
                        }
                        if isCur, let p = prog, p > 0 {
                            ProgressView(value: p).tint(accent665)
                                .frame(maxWidth: 220)
                                .scaleEffect(x: 1, y: 0.8, anchor: .leading)
                        }
                    }
                } else {
                    Group {
                        if isCur { Image(systemName: player.playing ? "speaker.wave.2.fill" : "speaker.fill").foregroundStyle(.white) }
                        else { Text("\(i + 1)").foregroundStyle(.secondary) }
                    }
                    .font(.system(size: 13.5)).frame(width: 30)
                    Text(t.title).font(.system(size: 15)).lineLimit(2).foregroundStyle(Color.primary)
                }
                Spacer(minLength: 8)
                if let d = t.duration, d > 0 {
                    Text(MusicTime.text(d))
                        .font(spoken ? .system(size: 13).monospacedDigit() : .caption)
                        .foregroundStyle(spoken ? Color.white.opacity(0.5) : Color.secondary)
                }
            }
            .padding(.vertical, 8)
            .frame(minHeight: spoken ? 60 : nil)
            .contentShape(Rectangle())
        }
        .buttonStyle(.plain)
        // 1.23.555 长按单集改底部弹窗（有声书/播客）；环境音长按菜单不变
        return Group {
            if spoken {
                btn555.onLongPressGesture(minimumDuration: 0.45) {
                    withAnimation(.spring(response: 0.32, dampingFraction: 0.86)) {
                        episode555 = t
                    }
                }
            } else {
                btn555.lockedContextMenu { TrackMenu(tracks: [t]) }
            }
        }
    }
}

/// 自定义歌词 / 封面接口
struct MusicAPISettingsView: View {
    @Environment(\.dismiss) private var dismiss
    @State private var lyrics = MusicOnline.customLyricsURL
    @State private var cover = MusicOnline.customCoverURL
    @State private var auth = MusicOnline.customAuth
    @State private var testing = false
    @State private var result: String?

    var body: some View {
        NavigationStack {
            Form { Group {
                Section {
                    TextField("https://example.com/lyrics", text: $lyrics).tint(.textSelection833)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                } header: { Text("歌词接口") } footer: {
                    Text("本地、服务器和文件内嵌都没有歌词时先查这里，查不到再查 LRCLIB。接口返回 LRC 文本，或 JSON 里的 lrc / lyrics / syncedLyrics 字段都可以。")
                }
                Section {
                    TextField("https://example.com/cover", text: $cover).tint(.textSelection833)
                        .keyboardType(.URL).textInputAutocapitalization(.never).autocorrectionDisabled()
                } header: { Text("封面接口") } footer: {
                    Text("专辑没有封面时先查这里，再查 iTunes。接口直接返回图片，或 JSON 里给 url / cover / image 字段都可以。「在线找封面」里也会排在第一个。")
                }
                Section {
                    SecureField("可留空", text: $auth).tint(.textSelection833)
                } header: { Text("Authorization 请求头") } footer: {
                    Text("地址里可以写 {title} {artist} {album} {duration}，会替换成歌名、歌手、专辑和秒数；不写的话会自动在后面加 ?title=&artist=&album=。兼容 LrcApi 这类自建服务。")
                }
                Section {
                    Button {
                        save()
                        testing = true; result = nil
                        Task {
                            let t = MusicPlayer.shared.current
                            let title = t?.title ?? "晴天", artist = t?.artist ?? "周杰伦", album = t?.album ?? "叶惠美"
                            var lines: [String] = []
                            if !lyrics.isEmpty {
                                let l = await MusicOnline.customLyrics(title: title, artist: artist, album: album, duration: t?.duration)
                                lines.append(l.map { "歌词：拿到 \(Lyrics.parse($0).count) 行" } ?? "歌词：没拿到")
                            }
                            if !cover.isEmpty {
                                let d = await MusicOnline.customCover(album: album, artist: artist)
                                lines.append(d.map { "封面：拿到 \($0.count / 1024) KB 图片" } ?? "封面：没拿到")
                            }
                            result = "用「\(title) - \(artist)」测试：" + (lines.isEmpty ? "没有填接口" : lines.joined(separator: "；"))
                            testing = false
                        }
                    } label: {
                        HStack { Text("测试"); if testing { Spacer(); ProgressView() } }
                    }
                    .disabled(testing || (lyrics.trimmed.isEmpty && cover.trimmed.isEmpty))
                    if let r = result { Text(r).font(.footnote).foregroundStyle(.secondary) }
                } footer: { Text("正在播放时用当前这首测试，否则用「晴天 - 周杰伦」。") }
            }.glassRows() }.whitePage758()   // 781 自定义接口白底深字（glassRows 认 isWhitePage758 给浅灰行）+字号锁定
            // 787 不设 presentationBackground（musicSheetGlass），内容白底不变
            .navigationTitle("自定义接口")
            .navigationBarTitleDisplayMode(.inline)
            .toolbar {
                ToolbarItem(placement: .cancellationAction) { Button("取消") { dismiss() } }
                ToolbarItem(placement: .confirmationAction) { Button("保存") { save(); dismiss() } }
            }
        }
    }

    private func save() {
        MusicOnline.customLyricsURL = lyrics
        MusicOnline.customCoverURL = cover
        MusicOnline.customAuth = auth
    }
}

/// 文件源 tab 的「音乐」一栏：已添加到音乐库的文件夹，按类型分组
struct MusicSourcesList: View {
    @State private var pendingRemove711: MusicFolder?   // 711 黄星移除先确认
    @ObservedObject private var store = MusicStore.shared
    @ObservedObject private var bookStore = MusicStore.books      // 1.23.188 有声书文件夹在有声书库
    @EnvironmentObject var sources: SourceStore
    var toast: (String) -> Void

    var body: some View {
        if MusicStore.allFolders.isEmpty {
            EmptyStateCard701(systemImage: "music.note.list",
                              title: "还没有音乐文件夹",
                              message: "进入已添加的网盘，在存放音乐、有声书或环境音的文件夹上长按，选「添加到音乐库」，再选目录里的内容。")
                .padding(.top, 20)
        } else {
            VStack(alignment: .leading, spacing: 0) {
                if let sc = store.scanning ?? bookStore.scanning {
                    HStack(spacing: 8) { ProgressView().controlSize(.small); Text("正在扫描 \(sc)").font(.system(size: 13)).foregroundStyle(SourceInk759.primary).lineLimit(1) }   // 781 白底深字+字号锁定
                        .padding(.horizontal, 20).padding(.top, 12)
                }
                ForEach(MusicKind.allCases) { k in
                    let fs = MusicStore.allFolders.filter { $0.k == k }
                    if !fs.isEmpty {
                        SourceSectionHeader759(title: k.title, count: fs.count)
                        SourceCard759 {
                            ForEach(Array(fs.enumerated()), id: \.element.id) { i, f in
                                if i > 0 { SourceDivider759() }
                                folderRow(f)
                            }
                        }
                    }
                }
            }
            .confirmationDialog("取消收藏「\(pendingRemove711?.title ?? "")」？",
                                isPresented: Binding(get: { pendingRemove711 != nil }, set: { if !$0 { pendingRemove711 = nil } }),
                                titleVisibility: .visible) {
                Button("取消收藏并从音乐库移除", role: .destructive) {
                    if let f = pendingRemove711 { store.removeFolder(f); toast("已取消收藏，并从音乐库移除") }
                    pendingRemove711 = nil
                }
                Button("取消", role: .cancel) { pendingRemove711 = nil }
            } message: { Text("网盘里的文件不受影响，之后可以重新收藏。") }
        }
    }

    @ViewBuilder private func folderRow(_ f: MusicFolder) -> some View {
        if let s = sources.source(f.sourceId) {
            NavigationLink(value: BrowseTarget(source: s, dir: f.dir, music: true, scope: .music)) {
                HStack(spacing: S750(14)) {
                    SourceIconTile759(symbol: f.k.icon,
                                      tint: f.k == .audiobook ? Color(red: 232/255, green: 166/255, blue: 76/255)
                                                              : Color(red: 155/255, green: 123/255, blue: 255/255))
                    SourceRowText759(title: f.dir?.name ?? "\(s.name) 全部",
                                     subtitle: "\(s.name) · \(MusicStore.store(for: f).tracks.filter { $0.folderId == f.id }.count) 个音频")
                    Spacer(minLength: S750(8))
                    FolderKindPill(folder: FolderRef(sourceID: s.id.uuidString, path: "/" + (f.dir?.name ?? f.title)),
                                   scope: .music, title: "\(s.name) / \(f.dir?.name ?? f.title)", owners: FolderRules.brands.map(\.name), source: s, dir: f.dir) { msg, _ in toast(msg) }
                    Button { pendingRemove711 = f } label: { SourceStar759() }
                    .buttonStyle(.borderless)
                    .accessibilityLabel("取消收藏")
                }
                .padding(.leading, S750(16)).padding(.trailing, S750(8))
                .frame(height: S750(56)).contentShape(Rectangle())
            }
            .buttonStyle(.plain)
            .lockedContextMenu {
                Button {
                    toast("正在刷新 \(f.title)…")
                    Task { await store.scan(f); toast(MusicStore.store(for: f).lastResult ?? "「\(f.title)」刷新已结束") }
                } label: { Label("刷新此文件夹", systemImage: "arrow.clockwise") }
                if s.kind != .pan115 {
                    // 949 有未读完/失败名单时显继续读取入口（自动续读没接上可手动点）
                    if let job949 = MusicStore.store(for: f).tagJob949(for: f) {
                        Button {
                            toast("继续读取 \(f.title) 的标签…")
                            Task { await MusicStore.store(for: f).resumeTagJob949(manual949: true); toast(MusicStore.store(for: f).lastResult ?? "「\(f.title)」标签读取完成") }
                        } label: {
                            Label(job949.finished ? "继续读取标签（重试失败 \(job949.failed.count) 首）"
                                                  : "继续读取标签（\(job949.done.count)/\(job949.total)）",
                                  systemImage: "tag")
                        }
                    }
                    Button { toast("正在读取 \(f.title) 的标签…"); Task { await store.readTags(f); toast(MusicStore.store(for: f).lastResult ?? "「\(f.title)」标签读取完成") } } label: { Label("重新读取标签", systemImage: "tag") }   // 933 结果也提示
                }
                MusicKindPicker(folder: f)
                Button(role: .destructive) { pendingRemove711 = f } label: { Label("从音乐库移除", systemImage: "trash") }
            }
        } else {
            HStack {
                Text("\(f.title)（文件源已删除）").foregroundStyle(.secondary)
                Spacer()
                Button { store.removeFolder(f) } label: {
                    Image(systemName: "minus.circle.fill").foregroundStyle(.red).frame(width: 38, height: 38).contentShape(Rectangle())
                }.buttonStyle(.borderless).accessibilityLabel("移除")
            }
            .padding(.horizontal, 16).frame(minHeight: 56)
        }
    }
}
